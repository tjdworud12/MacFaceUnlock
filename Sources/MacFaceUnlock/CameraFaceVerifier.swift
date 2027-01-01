import AVFoundation
import CoreMedia
import Foundation
import MacFaceUnlockCore
import Vision

enum CameraVerifierError: LocalizedError {
    case cameraPermissionDenied
    case cameraPermissionNotDetermined
    case noCameraDevice
    case sessionConfigurationFailed(String)
    case timeout
    case noFaceDetected
    case livenessFailed(observedYawDelta: Double, requiredYawDelta: Double)
    case insufficientConsecutiveFrames(matched: Int, required: Int, bestDistance: Double, threshold: Double)
    case matchFailed(bestDistance: Double, threshold: Double)

    var errorDescription: String? {
        switch self {
        case .cameraPermissionDenied:
            return L10n.t(
                "카메라 접근 권한이 거부되었습니다. 시스템 설정 > 개인정보 보호 및 보안 > 카메라에서 MacFaceUnlock를 허용하세요.",
                "Camera access denied. Enable MacFaceUnlock in System Settings > Privacy & Security > Camera."
            )
        case .cameraPermissionNotDetermined:
            return L10n.t("카메라 권한 확인에 실패했습니다.", "Failed to determine camera permission.")
        case .noCameraDevice:
            return L10n.t("사용 가능한 전면 카메라를 찾을 수 없습니다.", "No front camera device found.")
        case .sessionConfigurationFailed(let reason):
            return L10n.t("카메라 세션 구성 실패: \(reason)", "Camera session configuration failed: \(reason)")
        case .timeout:
            return L10n.t("얼굴 검증 시간이 초과되었습니다. (카메라 자동 종료됨)", "Face verification timed out (camera stopped).")
        case .noFaceDetected:
            return L10n.t("제한 시간 내에 유효한 얼굴이 검출되지 않았습니다.", "No valid face detected before timeout.")
        case .livenessFailed(let observed, let required):
            return String(
                format: L10n.t(
                    "움직임 확인(yaw 변화) 미충족: %.3f rad (필요: %.3f rad). 고개를 살짝 좌우로 움직여 주세요.",
                    "Head-motion check (yaw delta) not met: %.3f rad (needed: %.3f rad). Gently turn your head slightly."
                ),
                observed,
                required
            )
        case .insufficientConsecutiveFrames(let matched, let required, let best, let threshold):
            return String(
                format: L10n.t(
                    "정면 프레임 부족 (%d/%d프레임 일치, 최소 거리: %.4f <= %.4f). 정면을 1초간 바라본 뒤 살짝 돌려주세요.",
                    "Not enough frontal frames (%d/%d matched, min dist: %.4f <= %.4f). Hold still for 1s, then turn slightly."
                ),
                matched,
                required,
                best,
                threshold
            )
        case .matchFailed(let best, let threshold):
            return String(
                format: L10n.t(
                    "얼굴 특징 불일치 (최소 거리: %.4f, 허용 임계값: %.4f)",
                    "Face did not match (min dist: %.4f, threshold: %.4f)"
                ),
                best,
                threshold
            )
        }
    }
}

struct EnrollmentResult {
    let template: FaceTemplate
    let observedYawDelta: Double
}

struct VerificationResult {
    let matchedFrames: Int
    let bestDistance: Double
    let threshold: Double
    let observedYawDelta: Double
    let elapsedSeconds: Double
}

struct CameraProgress: Sendable {
    let progress: Double       // 0.0 ... 1.0
    let faceDetected: Bool
    let hint: String
}

/// Captures frames via AVFoundation and extracts Vision 2D face landmarks.
///
/// IMPORTANT LIMITATIONS (Prototype):
/// 1. Apple Vision does not expose a public Face ID / ArcFace identity embedding API.
///    This class computes a pose-normalized geometric ratio vector from `VNFaceLandmarks2D`.
///    It is suitable for local prototyping only — NOT a replacement for Touch ID / Face ID.
/// 2. 2D webcam yaw-delta liveness only deters static single-photo spoofing (basic 1st-layer mitigation).
///    It can still be bypassed by recorded video or 3D masks.
final class CameraFaceVerifier: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    private let sessionQueue = DispatchQueue(label: "com.macfaceunlock.camera.session")
    private let sampleQueue = DispatchQueue(label: "com.macfaceunlock.camera.sample")

    private var captureSession: AVCaptureSession?
    private var isProcessingFrame = false
    private var onProgress: ((CameraProgress) -> Void)?

    // Shared mutable state protected by `stateLock`.
    private let stateLock = NSLock()
    private var mode: CaptureMode = .idle
    private var finishSemaphore: DispatchSemaphore?
    private var capturedSamples: [[Double]] = []
    private var lastEnrollSampleTime: Date = .distantPast
    private var minYaw: Double = .greatestFiniteMagnitude
    private var maxYaw: Double = -.greatestFiniteMagnitude
    private var consecutiveMatches: Int = 0
    private var maxConsecutiveMatches: Int = 0
    private var bestDistance: Double = .greatestFiniteMagnitude
    private var sawAnyFace: Bool = false
    private var matchedStartTime: Date = Date()
    private var verificationResult: Result<VerificationResult, Error>?
    private var enrollmentResult: Result<EnrollmentResult, Error>?

    private enum CaptureMode {
        case idle
        case enroll(targetSamples: Int, minYawDelta: Double, minQuality: Float)
        case verify(
            template: FaceTemplate,
            threshold: Double,
            requiredConsecutive: Int,
            requiredYawDelta: Double,
            minQuality: Float
        )
    }

    // MARK: - Public API

    static func ensureCameraPermission() -> Bool {
        let status = AVCaptureDevice.authorizationStatus(for: .video)
        switch status {
        case .authorized:
            return true
        case .notDetermined:
            let sem = DispatchSemaphore(value: 0)
            var granted = false
            AVCaptureDevice.requestAccess(for: .video) { ok in
                granted = ok
                sem.signal()
            }
            _ = sem.wait(timeout: .now() + 30)
            return granted
        case .denied, .restricted:
            return false
        @unknown default:
            return false
        }
    }

    func enroll(
        targetSamples: Int = 20,
        minYawDelta: Double = 0.045,
        minQuality: Float = 0.25,
        timeoutSeconds: TimeInterval = 15.0,
        onSessionReady: ((AVCaptureSession?) -> Void)? = nil,
        onProgress: ((CameraProgress) -> Void)? = nil
    ) throws -> EnrollmentResult {
        guard Self.ensureCameraPermission() else {
            throw CameraVerifierError.cameraPermissionDenied
        }

        let sem = DispatchSemaphore(value: 0)
        stateLock.lock()
        mode = .enroll(targetSamples: targetSamples, minYawDelta: minYawDelta, minQuality: minQuality)
        finishSemaphore = sem
        capturedSamples = []
        lastEnrollSampleTime = .distantPast
        minYaw = .greatestFiniteMagnitude
        maxYaw = -.greatestFiniteMagnitude
        sawAnyFace = false
        enrollmentResult = nil
        self.onProgress = onProgress
        stateLock.unlock()

        try startSession(onSessionReady: onSessionReady)
        defer {
            stopSession(onSessionReady: onSessionReady)
            stateLock.lock()
            self.onProgress = nil
            stateLock.unlock()
        }

        let waitStatus = sem.wait(timeout: .now() + timeoutSeconds)
        stateLock.lock()
        let result = enrollmentResult
        let samples = capturedSamples
        let yawDelta = (maxYaw >= minYaw) ? (maxYaw - minYaw) : 0.0
        let hadFace = sawAnyFace
        mode = .idle
        stateLock.unlock()

        if let result = result {
            return try result.get()
        }
        if waitStatus == .timedOut {
            if !hadFace || samples.isEmpty {
                throw CameraVerifierError.noFaceDetected
            }
            if yawDelta < minYawDelta {
                throw CameraVerifierError.livenessFailed(
                    observedYawDelta: yawDelta,
                    requiredYawDelta: minYawDelta
                )
            }
            throw CameraVerifierError.timeout
        }
        throw CameraVerifierError.noFaceDetected
    }

    func verify(
        template: FaceTemplate,
        requiredConsecutive: Int = 4,
        requiredYawDelta: Double = 0.015,
        minQuality: Float = 0.20,
        timeoutSeconds: TimeInterval = 5.5,
        onSessionReady: ((AVCaptureSession?) -> Void)? = nil,
        onProgress: ((CameraProgress) -> Void)? = nil
    ) throws -> VerificationResult {
        guard Self.ensureCameraPermission() else {
            throw CameraVerifierError.cameraPermissionDenied
        }

        // Strict hard ceiling prevents a noisy enrollment from loosening verification too far.
        let adaptive = max(0.085, template.maxIntraDistance * 1.65)
        let threshold = min(adaptive, 0.16)

        let sem = DispatchSemaphore(value: 0)
        stateLock.lock()
        mode = .verify(
            template: template,
            threshold: threshold,
            requiredConsecutive: requiredConsecutive,
            requiredYawDelta: requiredYawDelta,
            minQuality: minQuality
        )
        finishSemaphore = sem
        minYaw = .greatestFiniteMagnitude
        maxYaw = -.greatestFiniteMagnitude
        consecutiveMatches = 0
        maxConsecutiveMatches = 0
        bestDistance = .greatestFiniteMagnitude
        sawAnyFace = false
        matchedStartTime = Date()
        verificationResult = nil
        self.onProgress = onProgress
        stateLock.unlock()

        try startSession(onSessionReady: onSessionReady)
        defer {
            stopSession(onSessionReady: onSessionReady)
            stateLock.lock()
            self.onProgress = nil
            stateLock.unlock()
        }

        let waitStatus = sem.wait(timeout: .now() + timeoutSeconds)
        stateLock.lock()
        let result = verificationResult
        let yawDelta = (maxYaw >= minYaw) ? (maxYaw - minYaw) : 0.0
        let best = bestDistance
        let peakConsecutive = maxConsecutiveMatches
        let hadFace = sawAnyFace
        mode = .idle
        stateLock.unlock()

        if let result = result {
            return try result.get()
        }
        if waitStatus == .timedOut {
            if !hadFace {
                throw CameraVerifierError.noFaceDetected
            }
            if best <= threshold && yawDelta < requiredYawDelta {
                throw CameraVerifierError.livenessFailed(
                    observedYawDelta: yawDelta,
                    requiredYawDelta: requiredYawDelta
                )
            }
            if best <= threshold && peakConsecutive < requiredConsecutive {
                throw CameraVerifierError.insufficientConsecutiveFrames(
                    matched: peakConsecutive,
                    required: requiredConsecutive,
                    bestDistance: best,
                    threshold: threshold
                )
            }
            throw CameraVerifierError.matchFailed(bestDistance: best, threshold: threshold)
        }
        throw CameraVerifierError.timeout
    }

    // MARK: - AVFoundation Session Lifecycle

    private func startSession(onSessionReady: ((AVCaptureSession?) -> Void)? = nil) throws {
        var configError: Error?
        var createdSession: AVCaptureSession?
        sessionQueue.sync {
            let session = AVCaptureSession()
            session.beginConfiguration()
            session.sessionPreset = .vga640x480

            guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front)
                ?? AVCaptureDevice.default(for: .video) else {
                session.commitConfiguration()
                configError = CameraVerifierError.noCameraDevice
                return
            }

            do {
                let input = try AVCaptureDeviceInput(device: device)
                guard session.canAddInput(input) else {
                    session.commitConfiguration()
                    configError = CameraVerifierError.sessionConfigurationFailed(L10n.t("카메라 입력 추가 불가", "Cannot add camera input"))
                    return
                }
                session.addInput(input)

                let output = AVCaptureVideoDataOutput()
                output.videoSettings = [
                    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
                ]
                output.alwaysDiscardsLateVideoFrames = true
                output.setSampleBufferDelegate(self, queue: sampleQueue)

                guard session.canAddOutput(output) else {
                    session.commitConfiguration()
                    configError = CameraVerifierError.sessionConfigurationFailed(L10n.t("비디오 출력 추가 불가", "Cannot add video output"))
                    return
                }
                session.addOutput(output)
                session.commitConfiguration()
                self.captureSession = session
                createdSession = session
                session.startRunning()
            } catch {
                session.commitConfiguration()
                configError = CameraVerifierError.sessionConfigurationFailed(error.localizedDescription)
            }
        }
        if let err = configError {
            throw err
        }
        onSessionReady?(createdSession)
    }

    private func stopSession(onSessionReady: ((AVCaptureSession?) -> Void)? = nil) {
        onSessionReady?(nil)
        sessionQueue.sync {
            guard let session = self.captureSession else { return }
            if session.isRunning {
                session.stopRunning()
            }
            self.captureSession = nil
        }
    }

    // MARK: - Sample Buffer Delegate

    func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        if isProcessingFrame { return }
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }

        stateLock.lock()
        let currentMode = mode
        stateLock.unlock()

        guard case .idle = currentMode else {
            isProcessingFrame = true
            defer { isProcessingFrame = false }
            processFrame(pixelBuffer: pixelBuffer, mode: currentMode)
            return
        }
    }

    private func processFrame(pixelBuffer: CVPixelBuffer, mode currentMode: CaptureMode) {
        let landmarksReq = VNDetectFaceLandmarksRequest()
        let qualityReq = VNDetectFaceCaptureQualityRequest()
        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: .up, options: [:])

        do {
            try handler.perform([landmarksReq, qualityReq])
        } catch {
            return
        }

        guard let face = landmarksReq.results?.first,
              let descriptor = Self.extractDescriptor(from: face) else {
            stateLock.lock()
            if case .verify = currentMode {
                consecutiveMatches = 0
            }
            let cb = self.onProgress
            stateLock.unlock()
            cb?(CameraProgress(progress: 0.0, faceDetected: false, hint: L10n.t("얼굴을 원 안에 맞춰 주세요", "Center your face in the circle")))
            return
        }

        let yaw = face.yaw?.doubleValue ?? 0.0
        let yawProxy = Self.continuousYawProxy(from: face) ?? yaw
        let quality: Float? = qualityReq.results?.first?.faceCaptureQuality

        stateLock.lock()
        sawAnyFace = true
        minYaw = min(minYaw, yawProxy)
        maxYaw = max(maxYaw, yawProxy)
        let yawDelta = maxYaw - minYaw
        stateLock.unlock()

        switch currentMode {
        case .idle:
            return

        case .enroll(let targetSamples, let minYawDelta, let minQuality):
            if let q = quality, q < minQuality { return }
            let isNearFrontal = abs(yaw) <= 0.22 // ~12.5°

            stateLock.lock()
            let now = Date()
            // Pace samples (~0.10s apart) so enrollment spans ~2s+ instead of 12 identical burst frames.
            if isNearFrontal && capturedSamples.count < targetSamples && now.timeIntervalSince(lastEnrollSampleTime) >= 0.10 {
                capturedSamples.append(descriptor)
                lastEnrollSampleTime = now
            }
            let count = capturedSamples.count
            let sampleRatio = Double(count) / Double(max(1, targetSamples))
            let yawRatio = min(1.0, yawDelta / max(0.001, minYawDelta))
            let overall = min(1.0, sampleRatio * 0.70 + yawRatio * 0.30)
            let hint: String
            if !isNearFrontal {
                hint = L10n.t("정면을 바라봐 주세요", "Look straight at the camera")
            } else if count < targetSamples {
                hint = L10n.t("정면 샘플 수집 중 (\(count)/\(targetSamples))", "Collecting samples (\(count)/\(targetSamples))")
            } else if yawDelta < minYawDelta {
                hint = L10n.t("고개를 좌우로 살짝(2~5°) 돌려 주세요", "Gently turn your head 2–5°")
            } else {
                hint = L10n.t("등록 완료 중...", "Finishing enrollment...")
            }
            let cb = self.onProgress
            let ready = (count >= targetSamples && yawDelta >= minYawDelta)
            if ready {
                let template = Self.buildTemplate(from: capturedSamples)
                enrollmentResult = .success(EnrollmentResult(template: template, observedYawDelta: yawDelta))
                let sem = finishSemaphore
                mode = .idle
                stateLock.unlock()
                cb?(CameraProgress(progress: 1.0, faceDetected: true, hint: L10n.t("등록 완료", "Enrollment complete")))
                sem?.signal()
                return
            }
            stateLock.unlock()
            cb?(CameraProgress(progress: overall, faceDetected: true, hint: hint))

        case .verify(let template, let threshold, let requiredConsecutive, let requiredYawDelta, let minQuality):
            if let q = quality, q < minQuality { return }
            // Score identity only on near-frontal frames; head-turn frames still feed yawDelta for liveness.
            let isNearFrontal = abs(yaw) <= 0.26 // ~15°
            guard isNearFrontal else { return }

            let dist = Self.euclideanDistance(descriptor, template.meanDescriptor)

            stateLock.lock()
            bestDistance = min(bestDistance, dist)
            if dist <= threshold {
                consecutiveMatches += 1
                maxConsecutiveMatches = max(maxConsecutiveMatches, consecutiveMatches)
            } else {
                consecutiveMatches = 0
            }

            let frameRatio = min(1.0, Double(maxConsecutiveMatches) / Double(max(1, requiredConsecutive)))
            let yawRatio = min(1.0, yawDelta / max(0.001, requiredYawDelta))
            let overall = min(1.0, frameRatio * 0.70 + yawRatio * 0.30)
            let hint: String
            if maxConsecutiveMatches < requiredConsecutive {
                hint = L10n.t("정면 유지 중 (\(maxConsecutiveMatches)/\(requiredConsecutive))", "Hold still (\(maxConsecutiveMatches)/\(requiredConsecutive))")
            } else if yawDelta < requiredYawDelta {
                hint = L10n.t("자연스럽게 살짝 움직여 주세요", "Move slightly")
            } else {
                hint = L10n.t("일치 확인!", "Matched!")
            }
            let cb = self.onProgress

            if maxConsecutiveMatches >= requiredConsecutive && yawDelta >= requiredYawDelta {
                let elapsed = Date().timeIntervalSince(matchedStartTime)
                verificationResult = .success(
                    VerificationResult(
                        matchedFrames: maxConsecutiveMatches,
                        bestDistance: bestDistance,
                        threshold: threshold,
                        observedYawDelta: yawDelta,
                        elapsedSeconds: elapsed
                    )
                )
                let sem = finishSemaphore
                mode = .idle
                stateLock.unlock()
                cb?(CameraProgress(progress: 1.0, faceDetected: true, hint: L10n.t("일치 확인", "Matched")))
                sem?.signal()
                return
            }
            stateLock.unlock()
            cb?(CameraProgress(progress: overall, faceDetected: true, hint: hint))
        }
    }

    // MARK: - Landmark Geometry Descriptor (Prototype)

    /// Continuous yaw-symmetry proxy derived from 2D landmarks:
    ///   (nose.x - leftEye.x) / (rightEye.x - leftEye.x)
    /// Unlike `VNFaceObservation.yaw` (which macOS Vision quantizes into 45° = 0.785 rad buckets),
    /// this shifts smoothly on natural 2–5° micro head motion while still rejecting a frozen photo.
    private static func continuousYawProxy(from face: VNFaceObservation) -> Double? {
        guard let lm = face.landmarks,
              let leftEye = centroid(of: lm.leftEye),
              let rightEye = centroid(of: lm.rightEye),
              let nose = centroid(of: lm.nose) else {
            return nil
        }
        let span = Double(rightEye.x - leftEye.x)
        guard abs(span) > 0.02 else { return nil }
        return Double(nose.x - leftEye.x) / span
    }
    /// Computes a 14-dimensional pose-normalized geometric ratio vector from Vision landmarks.
    private static func extractDescriptor(from face: VNFaceObservation) -> [Double]? {
        guard let lm = face.landmarks,
              let leftEye = centroid(of: lm.leftEye),
              let rightEye = centroid(of: lm.rightEye),
              let nose = centroid(of: lm.nose),
              let outerLips = lm.outerLips,
              let noseRegion = lm.nose,
              let leftEyeRegion = lm.leftEye,
              let rightEyeRegion = lm.rightEye,
              let contour = lm.faceContour,
              let leftBrow = centroid(of: lm.leftEyebrow),
              let rightBrow = centroid(of: lm.rightEyebrow) else {
            return nil
        }

        let mouthCenter = centroid(of: outerLips)
        let interOcular = distance(leftEye, rightEye)
        guard let mCenter = mouthCenter, interOcular > 0.01 else { return nil }

        let eyeMid = CGPoint(x: (leftEye.x + rightEye.x) / 2.0, y: (leftEye.y + rightEye.y) / 2.0)

        let leftEyeSpan = horizontalSpan(of: leftEyeRegion) / interOcular
        let rightEyeSpan = horizontalSpan(of: rightEyeRegion) / interOcular
        let eyeToNose = distance(eyeMid, nose) / interOcular
        let eyeToMouth = distance(eyeMid, mCenter) / interOcular
        let noseToMouth = distance(nose, mCenter) / interOcular
        let noseWidth = horizontalSpan(of: noseRegion) / interOcular
        let mouthWidth = horizontalSpan(of: outerLips) / interOcular
        let leftEyeToNose = distance(leftEye, nose) / interOcular
        let rightEyeToNose = distance(rightEye, nose) / interOcular
        let leftEyeToMouth = distance(leftEye, mCenter) / interOcular
        let rightEyeToMouth = distance(rightEye, mCenter) / interOcular
        let leftBrowHeight = distance(leftEye, leftBrow) / interOcular
        let rightBrowHeight = distance(rightEye, rightBrow) / interOcular
        let jawWidth = horizontalSpan(of: contour) / interOcular

        return [
            leftEyeSpan,
            rightEyeSpan,
            eyeToNose,
            eyeToMouth,
            noseToMouth,
            noseWidth,
            mouthWidth,
            leftEyeToNose,
            rightEyeToNose,
            leftEyeToMouth,
            rightEyeToMouth,
            leftBrowHeight,
            rightBrowHeight,
            jawWidth
        ]
    }

    private static func buildTemplate(from samples: [[Double]]) -> FaceTemplate {
        let dim = samples[0].count
        var mean = Array(repeating: 0.0, count: dim)
        for s in samples {
            for i in 0..<dim {
                mean[i] += s[i]
            }
        }
        let inv = 1.0 / Double(samples.count)
        for i in 0..<dim {
            mean[i] *= inv
        }
        var maxDist = 0.0
        for s in samples {
            maxDist = max(maxDist, euclideanDistance(s, mean))
        }
        return FaceTemplate(
            version: 1,
            createdAt: Date(),
            sampleCount: samples.count,
            meanDescriptor: mean,
            maxIntraDistance: maxDist
        )
    }

    private static func euclideanDistance(_ a: [Double], _ b: [Double]) -> Double {
        guard a.count == b.count else { return .greatestFiniteMagnitude }
        var sum = 0.0
        for i in a.indices {
            let d = a[i] - b[i]
            sum += d * d
        }
        return sqrt(sum)
    }

    private static func centroid(of region: VNFaceLandmarkRegion2D?) -> CGPoint? {
        guard let region = region, region.pointCount > 0 else { return nil }
        let pts = region.normalizedPoints
        var sx: CGFloat = 0
        var sy: CGFloat = 0
        for p in pts {
            sx += p.x
            sy += p.y
        }
        let c = CGFloat(pts.count)
        return CGPoint(x: sx / c, y: sy / c)
    }

    private static func horizontalSpan(of region: VNFaceLandmarkRegion2D) -> Double {
        let pts = region.normalizedPoints
        guard let minX = pts.map({ $0.x }).min(),
              let maxX = pts.map({ $0.x }).max() else {
            return 0.0
        }
        return Double(maxX - minX)
    }

    private static func distance(_ a: CGPoint, _ b: CGPoint) -> Double {
        let dx = Double(a.x - b.x)
        let dy = Double(a.y - b.y)
        return sqrt(dx * dx + dy * dy)
    }
}

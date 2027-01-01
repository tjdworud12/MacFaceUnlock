import AVFoundation
import SwiftUI

/// Live mirrored circular camera preview with a Face ID-style radial progress ring.
struct CameraPreviewRingView: View {
    let session: AVCaptureSession?
    let progress: Double       // 0.0 ... 1.0
    let faceDetected: Bool
    let isSuccess: Bool
    let hint: String

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var clampedProgress: Double {
        min(max(progress, 0.0), 1.0)
    }

    var body: some View {
        VStack(spacing: 12) {
            ZStack {
                // Background track ring
                Circle()
                    .stroke(Color.secondary.opacity(0.22), lineWidth: 5)
                    .frame(width: 196, height: 196)

                // Live camera feed clipped to circle
                Group {
                    if let session = session {
                        MirroredVideoPreview(session: session)
                    } else {
                        ZStack {
                            Color.secondary.opacity(0.10)
                            Image(systemName: isSuccess ? "checkmark" : "person.crop.circle")
                                .font(.system(size: 52, weight: .light))
                                .foregroundStyle(isSuccess ? .green : .secondary)
                        }
                    }
                }
                .frame(width: 180, height: 180)
                .clipShape(Circle())

                // Subtle oval alignment guide while capturing
                if session != nil && !isSuccess {
                    Ellipse()
                        .stroke(
                            faceDetected ? Color.primary.opacity(0.55) : Color.white.opacity(0.45),
                            style: StrokeStyle(lineWidth: 1.5, dash: faceDetected ? [] : [5, 5])
                        )
                        .frame(width: 104, height: 132)
                }

                // Animated radial progress gauge
                Circle()
                    .trim(from: 0, to: isSuccess ? 1.0 : clampedProgress)
                    .stroke(
                        isSuccess ? Color.green : (faceDetected ? Color.primary : Color.secondary),
                        style: StrokeStyle(lineWidth: 5, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-90))
                    .frame(width: 196, height: 196)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: clampedProgress)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: isSuccess)
            }

            if !hint.isEmpty {
                Text(hint)
                    .font(.callout)
                    .foregroundStyle(isSuccess ? .green : .secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
    }
}

private struct MirroredVideoPreview: NSViewRepresentable {
    let session: AVCaptureSession

    func makeNSView(context: Context) -> PreviewNSView {
        let view = PreviewNSView()
        view.attach(session: session)
        return view
    }

    func updateNSView(_ nsView: PreviewNSView, context: Context) {
        nsView.attach(session: session)
    }

    final class PreviewNSView: NSView {
        let previewLayer = AVCaptureVideoPreviewLayer()

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            // macOS layer-hosting order: assign `layer` BEFORE `wantsLayer = true`.
            previewLayer.videoGravity = .resizeAspectFill
            self.layer = previewLayer
            self.wantsLayer = true
            self.layerContentsRedrawPolicy = .duringViewResize
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        func attach(session: AVCaptureSession) {
            if previewLayer.session !== session {
                previewLayer.session = session
            }
            previewLayer.frame = bounds
            applyMirroring()
        }

        private func applyMirroring() {
            if let conn = previewLayer.connection, conn.isVideoMirroringSupported {
                conn.automaticallyAdjustsVideoMirroring = false
                conn.isVideoMirrored = true
            }
        }

        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            previewLayer.frame = bounds
            CATransaction.commit()
            applyMirroring()
        }
    }
}

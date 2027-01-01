import MacFaceUnlockCore
import XCTest

final class ASCIIKeyMapTests: XCTestCase {
    func testAllPrintableASCIICharactersAreMapped() {
        for code in 0x20...0x7E {
            guard let scalar = Unicode.Scalar(code) else {
                XCTFail("Invalid scalar for \(code)")
                continue
            }
            XCTAssertNotNil(ASCIIKeyMap.stroke(for: scalar), "Missing mapping for ASCII \(code) ('\(scalar)')")
        }
    }

    func testShiftFlagForUppercaseAndSymbols() {
        XCTAssertEqual(ASCIIKeyMap.stroke(for: "a"), ASCIIKeyStroke(keyCode: 0, needsShift: false))
        XCTAssertEqual(ASCIIKeyMap.stroke(for: "A"), ASCIIKeyStroke(keyCode: 0, needsShift: true))
        XCTAssertEqual(ASCIIKeyMap.stroke(for: "1"), ASCIIKeyStroke(keyCode: 18, needsShift: false))
        XCTAssertEqual(ASCIIKeyMap.stroke(for: "!"), ASCIIKeyStroke(keyCode: 18, needsShift: true))
        XCTAssertEqual(ASCIIKeyMap.stroke(for: " "), ASCIIKeyStroke(keyCode: 49, needsShift: false))
    }

    func testNonASCIIReturnsNil() {
        XCTAssertNil(ASCIIKeyMap.stroke(for: "한".unicodeScalars.first!))
        XCTAssertFalse(ASCIIKeyMap.isPureASCII("비밀번호123"))
        XCTAssertTrue(ASCIIKeyMap.isPureASCII("Passw0rd!@#"))
    }
}

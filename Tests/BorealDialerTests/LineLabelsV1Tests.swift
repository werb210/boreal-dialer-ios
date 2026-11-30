// BOREAL_DIALER_LINE_LABELS_v1 - incoming calls say which business line was called; "Calling from" picks the line.
import XCTest
@testable import BorealDialer

final class LineLabelsV1Tests: XCTestCase {
    func testReadsTheBusinessLineFromTheInvite() {
        XCTAssertEqual(CallLine.incomingSilo(["line": "Boreal Risk Management", "lineSilo": "BI"]), "BI")
        XCTAssertEqual(CallLine.incomingSilo(["line": "Keystone"]), "KS")
        XCTAssertEqual(CallLine.incomingSilo(["line": "Boreal%20Risk%20Management"]), "BI")
        XCTAssertNil(CallLine.incomingSilo(["callerName": "Tanya Voss"]))
        XCTAssertNil(CallLine.incomingSilo(["lineSilo": "BF"]))
        XCTAssertNil(CallLine.incomingSilo(nil))
    }

    func testRingingNameCarriesTheLineOnlyForBusinessLines() {
        XCTAssertEqual(CallLine.callKitName("Tanya Voss", silo: "BI"), "Risk Mgmt line · Tanya Voss")
        XCTAssertEqual(CallLine.callKitName("Tanya Voss", silo: "KS"), "Keystone line · Tanya Voss")
        XCTAssertEqual(CallLine.callKitName("Tanya Voss", silo: nil), "Tanya Voss")
        XCTAssertEqual(CallLine.callKitName("Tanya Voss", silo: "BF"), "Tanya Voss")
    }

    func testLineNamesUseTheBrandNames() {
        XCTAssertEqual(CallLine.name(forSilo: "BI"), "Boreal Risk Management")
        XCTAssertEqual(CallLine.name(forSilo: "bf"), "Boreal Financial")
        XCTAssertEqual(SiloLabel.name(forCode: "BI"), "Boreal Risk Management")
    }

    @MainActor
    func testCallingFromPicksTheOutgoingLine() {
        let picker = CallingFrom.shared
        let saved = picker.silo
        defer { picker.silo = saved }
        picker.silo = "BI"
        XCTAssertEqual(picker.line, .bi)
        picker.silo = nil
        XCTAssertNil(picker.line)
        XCTAssertTrue(picker.choices.starts(with: ["BF", "BI"]))
    }
}

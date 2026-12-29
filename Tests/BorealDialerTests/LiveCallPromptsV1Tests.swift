// BOREAL_DIALER_LIVE_PROMPTS_v1 + BOREAL_DIALER_PRE_CALL_BRIEF_v1 - parsing what BF-Server sends.
import XCTest
@testable import BorealDialer

final class LiveCallPromptsV1Tests: XCTestCase {
    func testParsesPromptsAndSkipsEmptyOnes() throws {
        let json = #"{"success":true,"data":{"prompts":[{"text":"They said \"five years\" - the application says 2 years.","topic":"Time in business","severity":"major","at":"2026-12-29T22:00:00.000Z"},{"text":""}]}}"#
        let prompts = LiveCallPromptParser.parse(Data(json.utf8))
        XCTAssertEqual(prompts.count, 1)
        XCTAssertEqual(prompts.first?.topic, "Time in business")
        XCTAssertTrue(prompts.first?.major ?? false)
        XCTAssertGreaterThan(prompts.first?.atMs ?? 0, 0)
    }

    func testBriefNeedsAContact() {
        XCTAssertNil(PreCallBrief.parse(Data(#"{"success":true,"data":{"found":false,"lines":["No contact on file for this number."]}}"#.utf8)))
        let brief = PreCallBrief.parse(Data(#"{"success":true,"data":{"found":true,"lines":["Rivera Ltd - In Review"],"questions":["Bank statements?"]}}"#.utf8))
        XCTAssertEqual(brief?.questions, ["Bank statements?"])
    }
}

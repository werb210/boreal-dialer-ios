// BOREAL_DIALER_ASK_MAYA_v1
import XCTest
@testable import BorealDialer

final class AskMayaV1Tests: XCTestCase {
    func testSpokenReplyDropsMarkdownAndLinks() {
        XCTAssertEqual(MayaVoice.spoken("**Acme** is at [Offer](https://x/y). _Call_ them"), "Acme is at Offer. Call them")
        XCTAssertEqual(MayaVoice.spoken(nil), "Maya didn't have an answer for that.")
        XCTAssertTrue(MayaVoice.spoken(String(repeating: "a ", count: 400)).hasSuffix("The rest is in the portal."))
    }

    func testConfirmPromptNamesWhoAndWhat() throws {
        let json = #"{"items":[{"id":"p1","kind":"sms","payload":{"to":"+15875550100","body":"Your offer is in."},"created_at":"2026-12-24T21:00:00.000Z"}]}"#
        let list = try JSONDecoder().decode(MayaVoice.PendingList.self, from: Data(json.utf8))
        XCTAssertEqual(MayaVoice.confirmPrompt(list.items![0]), "Maya drafted a text to +15875550100: Your offer is in. Send it?")
    }

    func testOneSessionPerDay() {
        let d = UserDefaults(suiteName: "askmaya.test")!
        d.removePersistentDomain(forName: "askmaya.test")
        let a = MayaVoice.sessionId(defaults: d, now: Date(timeIntervalSince1970: 1_798_000_000))
        XCTAssertEqual(a, MayaVoice.sessionId(defaults: d, now: Date(timeIntervalSince1970: 1_798_000_100)))
        XCTAssertNotEqual(a, MayaVoice.sessionId(defaults: d, now: Date(timeIntervalSince1970: 1_798_200_000)))
    }

    func testBodyMarksSiri() throws {
        let obj = try JSONSerialization.jsonObject(with: MayaVoice.body("what's due", sessionId: "s")) as? [String: String]
        XCTAssertEqual(obj?["surface"], "siri")
        XCTAssertEqual(obj?["message"], "what's due")
    }
}

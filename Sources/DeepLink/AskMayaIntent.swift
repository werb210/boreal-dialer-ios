// BOREAL_DIALER_ASK_MAYA_v1 (Todd 2026-12-24) - "Ask Maya in Boreal Dialer": Siri asks what you want, staff Maya does it
// (BF-Server POST /api/maya/message, staff audience) and Siri reads the answer back. Maya never sends a text on her own:
// she drafts it (maya_pending_actions) and Siri asks "Send it?" before it goes (POST /api/maya/pending-actions/:id/confirm).
import Foundation
#if canImport(AppIntents)
import AppIntents
#endif

enum MayaVoice {
    struct Reply: Decodable { let reply: String? }
    struct Pending: Decodable { let id: String; let kind: String?; let payload: Payload?; let created_at: String? }
    struct Payload: Decodable { let to: String?; let body: String?; let contact_name: String?; let name: String? }
    struct PendingList: Decodable { let items: [Pending]? }

    static let messagePath = "/maya/message"
    static let pendingPath = "/maya/pending-actions"
    static let sessionKey = "maya.voice.sessionId"

    /// One conversation per day, so "and text him too" follows on from the last question.
    static func sessionId(defaults: UserDefaults = .standard, now: Date = Date()) -> String {
        let day = ISO8601DateFormatter().string(from: now).prefix(10)
        if let saved = defaults.string(forKey: sessionKey), saved.hasPrefix(day + "|") { return String(saved.dropFirst(11)) }
        let id = UUID().uuidString.lowercased()
        defaults.set("\(day)|\(id)", forKey: sessionKey)
        return id
    }

    static func body(_ text: String, sessionId: String) throws -> Data {
        try JSONSerialization.data(withJSONObject: ["message": text, "surface": "siri", "sessionId": sessionId, "pathname": "/siri"])
    }

    /// Plain words for Siri: no markdown, links or long lists.
    static func spoken(_ reply: String?) -> String {
        var t = (reply ?? "").replacingOccurrences(of: #"\[([^\]]+)\]\([^)]+\)"#, with: "$1", options: .regularExpression)
        t = t.replacingOccurrences(of: #"[*_`#>]+"#, with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return "Maya didn't have an answer for that." }
        return t.count > 600 ? String(t.prefix(600)) + "... The rest is in the portal." : t
    }

    static func confirmPrompt(_ p: Pending) -> String {
        let who = p.payload?.contact_name ?? p.payload?.name ?? p.payload?.to ?? "them"
        let what = spoken(p.payload?.body).replacingOccurrences(of: #"[.!?\s]+$"#, with: "", options: .regularExpression)
        return "Maya drafted a text to \(who): \(what). Send it?"
    }
}

#if canImport(AppIntents)
@available(iOS 16.0, *)
struct AskMayaIntent: AppIntent {
    static var title: LocalizedStringResource = "Ask Maya"
    static var description = IntentDescription("Ask Maya, Boreal's assistant, a question or to do something. She reads the answer back and checks with you before sending anything.")

    @Parameter(title: "What do you want Maya to do?", requestValueDialog: "What do you want Maya to do?")
    var request: String

    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard TokenStorage.shared.getToken() != nil else {
            return .result(dialog: "Open Boreal Dialer and sign in first.")
        }
        let started = Date().addingTimeInterval(-5)
        let answer: String
        do {
            var req = try APIClient.shared.makeRequest(path: MayaVoice.messagePath, method: "POST",
                                                       body: try MayaVoice.body(request, sessionId: MayaVoice.sessionId()),
                                                       headers: ["X-Maya-Audience": "staff"])
            req.timeoutInterval = 45
            let data = try await APIClient.shared.makeAuthorizedRequest(req)
            answer = MayaVoice.spoken((try? JSONDecoder().decode(MayaVoice.Reply.self, from: data))?.reply)
        } catch {
            return .result(dialog: "I couldn't reach Maya right now.")
        }
        // A text Maya drafted just now waits for your yes.
        if let draft = try? await newDraft(since: started) {
            try await requestConfirmation(result: .result(dialog: "\(MayaVoice.confirmPrompt(draft))"))
            do {
                let req = try APIClient.shared.makeRequest(path: "\(MayaVoice.pendingPath)/\(draft.id)/confirm", method: "POST", body: Data("{}".utf8))
                _ = try await APIClient.shared.makeAuthorizedRequest(req)
                return .result(dialog: "Sent.")
            } catch {
                return .result(dialog: "The text didn't send. It's waiting in the portal for you.")
            }
        }
        return .result(dialog: "\(answer)")
    }

    private func newDraft(since: Date) async throws -> MayaVoice.Pending? {
        let req = try APIClient.shared.makeRequest(path: MayaVoice.pendingPath, method: "GET")
        let data = try await APIClient.shared.makeAuthorizedRequest(req)
        let items = (try JSONDecoder().decode(MayaVoice.PendingList.self, from: data)).items ?? []
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return items.first { p in
            guard let s = p.created_at, let d = iso.date(from: s) ?? ISO8601DateFormatter().date(from: s) else { return false }
            return d >= since
        }
    }
}
#endif

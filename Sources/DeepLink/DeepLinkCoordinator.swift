import Foundation
#if canImport(AppIntents)
import AppIntents
#endif
import Combine

enum DialerDeepLink: Equatable {
    case phone(String, start: Bool)
    case contact(id: String, start: Bool)
    case newCall
}

enum DialerDeepLinkParser {
    static func parse(_ url: URL) -> DialerDeepLink? {
        guard url.scheme?.lowercased() == "borealdialer" else { return nil }

        if url.host?.lowercased() == "new-call", url.query == nil {
            return .newCall
        }

        guard
            url.host?.lowercased() == "call",
            let components = URLComponents(
                url: url,
                resolvingAgainstBaseURL: false
            ),
            let queryItems = components.queryItems,
            !queryItems.isEmpty
        else {
            return nil
        }

        let allowedNames: Set<String> = [
            "phone",
            "number",
            "contactId",
            "start"
        ]

        guard queryItems.allSatisfy({
            allowedNames.contains($0.name)
        }) else {
            return nil
        }

        let uniqueNames = Set(queryItems.map { $0.name })

        guard uniqueNames.count == queryItems.count else {
            return nil
        }

        let values: [String: String] = Dictionary(
            uniqueKeysWithValues: queryItems.map {
                ($0.name, $0.value ?? "")
            }
        )

        let start: Bool

        switch values["start"] {
        case nil, "false":
            start = false

        case "true":
            start = true

        default:
            return nil
        }

        if let rawPhone = values["number"], values.count == 1,
           let phone = normalizedPhone(rawPhone) {
            return .phone(phone, start: true)
        }

        if
            let rawPhone = values["phone"],
            values["contactId"] == nil,
            values["number"] == nil,
            let phone = normalizedPhone(rawPhone)
        {
            return .phone(
                phone,
                start: start
            )
        }

        if
            let contactId = values["contactId"],
            values["phone"] == nil,
            values["number"] == nil,
            !contactId.isEmpty,
            contactId.count <= 128,
            contactId.range(
                of: #"^[A-Za-z0-9_-]+$"#,
                options: String.CompareOptions.regularExpression
            ) != nil
        {
            return .contact(
                id: contactId,
                start: start
            )
        }

        return nil
    }

    static func normalizedPhone(
        _ raw: String
    ) -> String? {
        let trimmed = raw.trimmingCharacters(
            in: .whitespacesAndNewlines
        )

        guard trimmed.first == "+" else {
            return nil
        }

        guard trimmed.count <= 16 else {
            return nil
        }

        let digits = trimmed.dropFirst()

        guard digits.count >= 7 else {
            return nil
        }

        guard digits.allSatisfy({ $0.isNumber }) else {
            return nil
        }

        return trimmed
    }
}

@MainActor
final class DeepLinkCoordinator: ObservableObject {
    static let shared = DeepLinkCoordinator()

    @Published
    private(set) var pending: DialerDeepLink?
    // BOREAL_DIALER_v901_WIDGET_NO_AUTODIAL - when the waiting link arrived. A link that sat waiting (signed out,
    // Face ID lock, keypad not on screen) only fills the number; it never dials later on its own.
    private var receivedAt: Date?
    static let autoStartWindow: TimeInterval = 15

    private init() {}

    /// Unit-tested rule: a link still dials only if it asked to and is fresh.
    nonisolated static func settled(_ link: DialerDeepLink, receivedAt: Date?, now: Date = Date()) -> DialerDeepLink {
        guard case .phone(let phone, true) = link else { return link }
        guard let receivedAt, now.timeIntervalSince(receivedAt) <= autoStartWindow else { return .phone(phone, start: false) }
        return link
    }

    @discardableResult
    func receive(_ url: URL) -> Bool {
        guard let link = DialerDeepLinkParser.parse(url) else {
            return false
        }

        guard case .idle = VoiceEngine.shared.state else {
            return false
        }

        // Preserve the deep link while authentication/bootstrap completes.
        receivedAt = Date()
        pending = link
        return true
    }

    func consumeWhenAuthenticated() -> DialerDeepLink? {
        guard AuthService.shared.isAuthenticated else {
            return nil
        }

        defer {
            pending = nil
            receivedAt = nil
        }

        return pending.map { Self.settled($0, receivedAt: receivedAt) }
    }
}

// BOREAL_DIALER_APP_INTENTS_v247
// Siri, Spotlight and the Shortcuts app. Answers come from the same snapshot
// the Watch complication reads, so they work without opening the app.
enum BorealIntentText {
    static func nextMeeting(_ meeting: (title: String, startsAt: Date)?, now: Date,
                            calendar: Calendar = .current, locale: Locale = .current) -> String {
        guard let meeting, meeting.startsAt > now else {
            return "You have no upcoming meetings in Boreal."
        }
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeStyle = .short
        formatter.dateStyle = calendar.isDate(meeting.startsAt, inSameDayAs: now) ? .none : .medium
        return "Your next meeting is \(meeting.title) at \(formatter.string(from: meeting.startsAt))."
    }

    static func due(missedCalls: Int, tasksDue: Int) -> String {
        if missedCalls <= 0 && tasksDue <= 0 {
            return "Nothing is due in Boreal right now."
        }
        var parts: [String] = []
        if missedCalls > 0 { parts.append("\(missedCalls) missed call\(missedCalls == 1 ? "" : "s")") }
        if tasksDue > 0 { parts.append("\(tasksDue) task\(tasksDue == 1 ? "" : "s") due") }
        return "You have " + parts.joined(separator: " and ") + "."
    }
}

#if canImport(AppIntents)
@available(iOS 16.0, *)
struct NewBorealCallIntent: AppIntent {
    static var title: LocalizedStringResource = "New Boreal Call"
    static var description = IntentDescription("Opens the Boreal Dialer keypad.")
    static var openAppWhenRun: Bool = true

    @MainActor
    func perform() async throws -> some IntentResult {
        if let url = URL(string: "borealdialer://new-call") {
            DeepLinkCoordinator.shared.receive(url)
        }
        return .result()
    }
}

@available(iOS 16.0, *)
struct NextBorealMeetingIntent: AppIntent {
    static var title: LocalizedStringResource = "Next Boreal Meeting"
    static var description = IntentDescription("Tells you your next meeting.")

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let text = BorealIntentText.nextMeeting(WatchSnapshotSync.nextMeeting(), now: Date())
        return .result(dialog: "\(text)")
    }
}

@available(iOS 16.0, *)
struct BorealDueIntent: AppIntent {
    static var title: LocalizedStringResource = "What's Due in Boreal"
    static var description = IntentDescription("Tells you your missed calls and tasks due.")

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let snapshot = WatchSnapshotSync.lastPublished()
        let text = BorealIntentText.due(missedCalls: snapshot.missedCalls, tasksDue: snapshot.tasksDue)
        return .result(dialog: "\(text)")
    }
}

@available(iOS 16.0, *)
struct BorealAppShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        // BOREAL_DIALER_SIRI_CALL_CLIENT_v320
        AppShortcut(intent: CallBorealClientIntent(), phrases: [
            "Call a client with \(.applicationName)",
            "Call someone in \(.applicationName)"
        ])
        // BOREAL_DIALER_v593_SIRI_TEXT_CLIENT
        AppShortcut(intent: TextBorealClientIntent(), phrases: [
            "Text a client with \(.applicationName)",
            "Send a \(.applicationName) text"
        ])
        AppShortcut(intent: NewBorealCallIntent(), phrases: [
            "New call in \(.applicationName)",
            "Start a \(.applicationName) call"
        ])
        AppShortcut(intent: NextBorealMeetingIntent(), phrases: [
            "What is my next meeting in \(.applicationName)",
            "Next \(.applicationName) meeting"
        ])
        AppShortcut(intent: BorealDueIntent(), phrases: [
            "What is due in \(.applicationName)",
            "Show my \(.applicationName) callbacks"
        ])
        // BOREAL_DIALER_v821 - Siri / Shortcuts briefings (StaffBriefingIntents.swift). Eight shortcuts in all; Apple's
        // limit is ten per app.
        AppShortcut(intent: CallNextFollowUpIntent(), phrases: [
            "Call my next follow-up in \(.applicationName)",
            "Call my next \(.applicationName) follow-up",
            "Start my next follow-up call with \(.applicationName)"
        ])
        AppShortcut(intent: ReadMissedClientMessagesIntent(), phrases: [
            "Read my missed client messages in \(.applicationName)",
            "Read my \(.applicationName) messages",
            "Any client messages in \(.applicationName)"
        ])
        AppShortcut(intent: WhoCalledMeIntent(), phrases: [
            "Who called me on \(.applicationName)",
            "Who called me in \(.applicationName)",
            "Read my missed \(.applicationName) calls"
        ])
        // BOREAL_DIALER_v823_VOICE_NOTES - nine shortcuts in all (Apple's limit is ten).
        // BOREAL_DIALER_ASK_MAYA_v1 - ten shortcuts in all (Apple's limit).
        AppShortcut(intent: AskMayaIntent(), phrases: [
            "Ask Maya in \(.applicationName)",
            "Ask \(.applicationName) Maya",
            "Tell Maya in \(.applicationName)"
        ])
        AppShortcut(intent: RecordBorealNoteIntent(), phrases: [
            "Record a note in \(.applicationName)",
            "Add a \(.applicationName) note",
            "Take a note with \(.applicationName)"
        ])
    }
}
#endif

#if canImport(AppIntents)
// BOREAL_DIALER_v823_VOICE_NOTES - "Record a note in Boreal Dialer": opens the app on the voice-note sheet for the
// last call's client (the same as the "Boreal Voice Note" control and the Action Button).
@available(iOS 16.0, *)
struct RecordBorealNoteIntent: AppIntent {
    static var title: LocalizedStringResource = "Record a Boreal Note"
    static var description = IntentDescription("Dictate a note for your last call's client. It is saved to their Boreal timeline.")
    static var openAppWhenRun: Bool = true

    @MainActor
    func perform() async throws -> some IntentResult {
        await StaffActionRouter.shared.run(.voiceNote)
        return .result()
    }
}
#endif

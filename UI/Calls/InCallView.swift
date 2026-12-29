// BOREAL_DIALER_IN_CALL_SCREEN_v37
// A call in progress used to be three bare Text views stacked under the keypad:
// "On call with +15875551234", a timer, the controls, and a red "End Call". No
// caller name, no state, and the keypad still underneath it.
//
// This is the full-screen call, covering the keypad while a call is up. The
// name comes from POST /api/voice/resolve-caller, which is what the portal uses
// to turn a number into a contact - so an inbound call from a known client
// shows their name rather than their number.
// BOREAL_DIALER_RESOLVE_CALLER_CONTRACT_v45
import SwiftUI

@MainActor
final class InCallViewModel: ObservableObject {
    @Published var callerName: String?
    @Published var callerCompany: String?
    // BOREAL_DIALER_v821 - the caller card fetched here (outgoing calls, or an incoming call nothing named yet).
    @Published var card: CallerCard?

    private var resolvedFor: String?

    // Best effort: an unresolved number simply shows as a number.
    // BOREAL_DIALER_v821 - a card already known for this call (invite parameters or the ringing lookup) is used as is;
    // otherwise GET /voice/caller-card, and the v45 resolve-caller lookup only if that fails.
    func resolve(number: String?) async {
        guard let number, !number.isEmpty, resolvedFor != number else { return }
        resolvedFor = number
        if let known = CallerCardStore.shared.card(for: number) {
            apply(known)
            return
        }
        if let fetched = try? await CallerCardService.fetch(phone: number), fetched.isDisplayable {
            guard resolvedFor == number else { return }
            CallerCardStore.shared.set(fetched, handle: number)
            apply(fetched)
            return
        }
        do {
            let resolved = try await CallerResolver.resolve(phone: number)
            guard resolvedFor == number else { return }
            callerName = resolved.displayName
            callerCompany = resolved.company
        } catch {
            callerName = nil
            callerCompany = nil
        }
    }

    // BOREAL_DIALER_v821
    func apply(_ card: CallerCard) {
        self.card = card
        callerName = card.name
        callerCompany = card.company
    }

    func clear() {
        callerName = nil
        callerCompany = nil
        card = nil
        resolvedFor = nil
    }
}


// BOREAL_DIALER_LIVE_PROMPTS_v1 (Todd 2026-12-29) - while a client talks, BF-Server compares what they say with their file;
// a mismatch ("They said 5 years in business - the application says 2") shows here during the call, for staff only.
// The dialer asks every 5 seconds (GET /calls/live-prompts?since=). Each prompt can be dismissed.
// BOREAL_DIALER_PRE_CALL_BRIEF_v1 - the brief and questions to ask (GET /calls/brief?phone=), tucked under the card.
struct LiveCallPrompt: Identifiable, Equatable {
    let id: String
    let text: String
    let topic: String
    let major: Bool
    let atMs: Double
}

enum LiveCallPromptParser {
    /// { success, data: { prompts: [{ text, topic, severity, at }] } } - malformed items are skipped.
    static func parse(_ data: Data) -> [LiveCallPrompt] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [] }
        let body = (root["data"] as? [String: Any]) ?? root
        let list = body["prompts"] as? [[String: Any]] ?? []
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return list.compactMap { p in
            guard let text = p["text"] as? String, !text.isEmpty else { return nil }
            let atString = p["at"] as? String ?? ""
            let at = (iso.date(from: atString)?.timeIntervalSince1970 ?? 0) * 1000
            return LiveCallPrompt(id: "\(atString)|\(text)", text: String(text.prefix(400)),
                                  topic: (p["topic"] as? String) ?? "", major: (p["severity"] as? String) == "major", atMs: at)
        }
    }
}

struct PreCallBrief: Equatable {
    let lines: [String]
    let questions: [String]
    static func parse(_ data: Data) -> PreCallBrief? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let body = (root["data"] as? [String: Any]) ?? root
        guard (body["found"] as? Bool) == true else { return nil }
        let lines = (body["lines"] as? [String] ?? []).prefix(6).map { String($0.prefix(200)) }
        let questions = (body["questions"] as? [String] ?? []).prefix(4).map { String($0.prefix(200)) }
        return lines.isEmpty && questions.isEmpty ? nil : PreCallBrief(lines: Array(lines), questions: Array(questions))
    }
}

@MainActor
final class LiveCallAssistModel: ObservableObject {
    @Published var prompts: [LiveCallPrompt] = []
    @Published var brief: PreCallBrief?
    private var sinceMs: Double = Date().timeIntervalSince1970 * 1000
    private var dismissed = Set<String>()

    func dismiss(_ p: LiveCallPrompt) {
        dismissed.insert(p.id)
        prompts.removeAll { $0.id == p.id }
    }

    func loadBrief(number: String?) async {
        guard brief == nil, let number, !number.isEmpty,
              let encoded = PhoneFormat.e164(number).addingPercentEncoding(withAllowedCharacters: .alphanumerics) else { return }
        guard let request = try? APIClient.shared.makeRequest(path: "/calls/brief?phone=\(encoded)", method: "GET"),
              let data = try? await APIClient.shared.makeAuthorizedRequest(request) else { return }
        brief = PreCallBrief.parse(data)
    }

    /// Runs for the life of the call screen's task; stops when the task is cancelled.
    func poll(isLive: @escaping @MainActor () -> Bool) async {
        while !Task.isCancelled {
            if isLive(), let request = try? APIClient.shared.makeRequest(path: "/calls/live-prompts?since=\(Int(sinceMs))", method: "GET"),
               let data = try? await APIClient.shared.makeAuthorizedRequest(request) {
                let fresh = LiveCallPromptParser.parse(data).filter { !dismissed.contains($0.id) && !prompts.contains($0) }
                if let newest = fresh.map(\.atMs).max() { sinceMs = max(sinceMs, newest) }
                if !fresh.isEmpty { prompts = Array((fresh.reversed() + prompts).prefix(4)) }
            }
            try? await Task.sleep(nanoseconds: 5_000_000_000)
        }
    }
}

struct LiveCallPromptsView: View {
    @ObservedObject var model: LiveCallAssistModel
    var body: some View {
        VStack(spacing: 8) {
            ForEach(model.prompts) { p in
                HStack(alignment: .top, spacing: 10) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(p.topic.isEmpty ? "ASK ABOUT THIS" : "ASK ABOUT THIS · \(p.topic.uppercased())")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(p.major ? Theme.red : Theme.away)
                        Text(p.text)
                            .font(.system(size: 15))
                            .foregroundColor(Theme.text)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    Button { model.dismiss(p) } label: {
                        Image(systemName: "xmark").font(.system(size: 13, weight: .semibold)).foregroundColor(Theme.muted)
                            .frame(width: 32, height: 32)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Dismiss")
                }
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 14).fill(Theme.surface2))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(p.major ? Theme.red : Theme.away, lineWidth: 1))
            }
        }
    }
}

struct PreCallBriefView: View {
    let brief: PreCallBrief
    @State private var open = false
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { open.toggle() } label: {
                HStack {
                    Text("Brief").font(.system(size: 14, weight: .semibold)).foregroundColor(Theme.text)
                    Spacer()
                    Image(systemName: open ? "chevron.up" : "chevron.down").foregroundColor(Theme.muted)
                }
                .frame(minHeight: 32)
            }
            .buttonStyle(.plain)
            if open {
                ForEach(brief.lines, id: \.self) { Text($0).font(.system(size: 13)).foregroundColor(Theme.muted) }
                if !brief.questions.isEmpty {
                    Text("Ask").font(.system(size: 12, weight: .semibold)).foregroundColor(Theme.text).padding(.top, 4)
                    ForEach(brief.questions, id: \.self) { Text("• " + $0).font(.system(size: 13)).foregroundColor(Theme.muted) }
                }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 14).fill(Theme.surface2))
    }
}

struct InCallView: View {
    @ObservedObject var voiceEngine = VoiceEngine.shared
    @ObservedObject var conference = ConferenceSession.shared
    @StateObject private var viewModel = InCallViewModel()
    // BOREAL_DIALER_v821 - a card that lands while the call is up (the ringing lookup finishing late) shows at once.
    @ObservedObject private var cardStore = CallerCardStore.shared
    @State private var crmContact: SummaryContactLink?
    @StateObject private var assist = LiveCallAssistModel() // BOREAL_DIALER_LIVE_PROMPTS_v1

    private var card: CallerCard? { cardStore.card(for: number) ?? viewModel.card }

    private var number: String? { TwilioVoiceManager.shared.activeNumber }

    private var statusLine: String {
        switch voiceEngine.state {
        // BOREAL_DIALER_v829_RELIABILITY - "Ringing…" once their phone rings; "Connecting…" between Answer and audio.
        case .dialing: return voiceEngine.remoteRinging ? "Ringing…" : "Calling…"
        case .ringing: return "Ringing…"
        case .active:
            // BOREAL_DIALER_v830_DIALER_CONTROLS - a signal drop or a hold is not a dead call: say which it is.
            if voiceEngine.isReconnecting { return "Reconnecting…" }
            if voiceEngine.isOnHold { return "On hold · " + formatDuration(voiceEngine.callDuration) }
            return voiceEngine.isConnecting ? "Connecting…" : formatDuration(voiceEngine.callDuration)
        case .ended: return "Call ended"
        case .failed: return "Call failed"
        case .idle: return ""
        }
    }

    private var isConnected: Bool {
        if case .active = voiceEngine.state { return true }
        return false
    }

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 40)

            VStack(spacing: 14) {
                AvatarCircle(name: viewModel.callerName ?? PhoneFormat.display(number).ifEmpty("Unknown"), size: 96)

                Text(viewModel.callerName ?? PhoneFormat.display(number).ifEmpty("Unknown"))
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundColor(Theme.text)
                    .multilineTextAlignment(.center)

                if let company = viewModel.callerCompany, !company.isEmpty {
                    Text(company)
                        .font(.system(size: 15))
                        .foregroundColor(Theme.muted)
                }

                // The number stays visible even when a name resolved - staff
                // read it back to clients constantly.
                if viewModel.callerName != nil, let number, !number.isEmpty {
                    Text(PhoneFormat.display(number))
                        .font(.system(size: 14))
                        .foregroundColor(Theme.faint)
                }

                Text(statusLine)
                    .font(.system(size: 17, design: isConnected ? .monospaced : .default))
                    .foregroundColor(isConnected ? Theme.greenBright : Theme.muted)
            }

            // BOREAL_DIALER_v821 - who this is, where they are in the pipeline, and what was said last time.
            if let card, card.isDisplayable {
                CallerCardView(card: card) { contactId in
                    crmContact = SummaryContactLink(id: contactId, name: card.name)
                }
                .padding(.horizontal, 20)
                .padding(.top, 18)
            }

            // BOREAL_DIALER_PRE_CALL_BRIEF_v1 + BOREAL_DIALER_LIVE_PROMPTS_v1
            if let brief = assist.brief {
                PreCallBriefView(brief: brief)
                    .padding(.horizontal, 20)
                    .padding(.top, 10)
            }
            if !assist.prompts.isEmpty {
                LiveCallPromptsView(model: assist)
                    .padding(.horizontal, 20)
                    .padding(.top, 10)
            }

            Spacer()

            ActiveCallControls()

            Spacer(minLength: 24)

            Button {
                // BOREAL_DIALER_v817_CALLS - hang up through CallKit
                // (CXEndCallAction), which disconnects the Twilio leg; ending
                // only the Twilio leg left CallKit holding a stale call.
                VoiceEngine.shared.hangUp()
                conference.clear()
                viewModel.clear()
            } label: {
                Image(systemName: "phone.down.fill")
                    .font(.system(size: 26))
                    .foregroundColor(.white)
                    .frame(width: 72, height: 72)
                    .background(Circle().fill(Theme.red))
            }
            .buttonStyle(.plain)
            .padding(.bottom, 36)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.bg.ignoresSafeArea())
        .task(id: number) { await viewModel.resolve(number: number) }
        .task(id: number) { await assist.loadBrief(number: number) }
        .task { await assist.poll(isLive: { if case .active = VoiceEngine.shared.state { return true } else { return false } }) }
        // BOREAL_DIALER_v821 - "Open in CRM": the contact record over the call screen; the call keeps going.
        .sheet(item: $crmContact) { link in
            NavigationStack {
                ContactDetailView(
                    contact: CRMContact(id: link.id, name: link.name, firstName: nil, lastName: nil, email: nil,
                                        phone: number, companyName: card?.company, leadStatus: nil),
                    onMessage: {}
                )
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Back to call") { crmContact = nil }
                    }
                }
            }
        }
    }
}

// BOREAL_DIALER_v821 - the caller card on the in-call screen.
struct CallerCardView: View {
    let card: CallerCard
    var onOpen: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                if let stage = card.stage {
                    Text(stage)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(Theme.onGreen)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(Theme.greenBright))
                        .accessibilityLabel("Stage \(stage)")
                }
                ForEach(Array(card.tags.prefix(2)), id: \.self) { tag in
                    Text(tag)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(Theme.muted)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().stroke(Theme.line2, lineWidth: 1))
                }
                Spacer(minLength: 0)
            }
            if let note = card.lastNote {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Last note")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(Theme.faint)
                    Text(note)
                        .font(.system(size: 14))
                        .foregroundColor(Theme.text)
                        .lineLimit(4)
                }
            }
            if let contactId = card.contactId {
                Button {
                    onOpen(contactId)
                } label: {
                    Label("Open in CRM", systemImage: "person.text.rectangle")
                        .font(.system(size: 14, weight: .semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .tint(Theme.greenBright)
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 14).fill(Theme.surface2))
    }
}

private func formatDuration(_ seconds: Int) -> String {
    let m = seconds / 60
    let s = seconds % 60
    if m >= 60 {
        return String(format: "%d:%02d:%02d", m / 60, m % 60, s)
    }
    return String(format: "%d:%02d", m, s)
}

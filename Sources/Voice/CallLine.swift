import Foundation

/// BOREAL_DIALER_LINE_LABELS_v1 (Todd 2026-11-30) - which business line a call is on. Incoming calls say which line was
/// called (BF-Server puts "line" and "lineSilo" on the invite for the business lines; the main Boreal Financial line
/// carries none), and "Calling from" picks the line an outgoing call shows to the person called.
enum CallLine {
    static func name(forSilo silo: String) -> String {
        switch silo.uppercased() {
        case "BI": return "Boreal Risk Management"
        case "KS": return "Keystone"
        case "SLF": return "Site Level Financial"
        default: return "Boreal Financial"
        }
    }

    /// Short enough for the CallKit ringing screen.
    static func shortName(forSilo silo: String) -> String {
        switch silo.uppercased() {
        case "BI": return "Risk Mgmt"
        case "KS": return "Keystone"
        case "SLF": return "SLF"
        default: return "Boreal"
        }
    }

    /// The business line an incoming invite was for; nil for the main Boreal Financial line.
    static func incomingSilo(_ parameters: [String: String]?) -> String? {
        guard let parameters else { return nil }
        if let silo = parameters["lineSilo"]?.trimmingCharacters(in: .whitespaces).uppercased(), !silo.isEmpty {
            return silo == "BF" ? nil : silo
        }
        guard let label = parameters["line"].map(CallerCard.decodedParameter)?.lowercased() else { return nil }
        if label.contains("risk") { return "BI" }
        if label.contains("keystone") { return "KS" }
        if label.contains("site level") { return "SLF" }
        return nil
    }

    /// What CallKit shows for a call on a business line: "Risk Mgmt line · Tanya Voss".
    static func callKitName(_ name: String, silo: String?) -> String {
        guard let silo, silo.uppercased() != "BF" else { return name }
        return "\(shortName(forSilo: silo)) line · \(name)"
    }
}

/// BOREAL_DIALER_LINE_LABELS_v1 - "Calling from" on the keypad: the line an outgoing call goes out on. nil follows the
/// app's current line. Kept between launches.
@MainActor
final class CallingFrom: ObservableObject {
    static let shared = CallingFrom()
    private static let storageKey = "callingFromSilo"

    @Published var silo: String? {
        didSet { UserDefaults.standard.set(silo, forKey: Self.storageKey) }
    }

    private init() {
        silo = UserDefaults.standard.string(forKey: Self.storageKey)
    }

    /// The line to place the call on, when one was picked.
    var line: VoiceEngine.Line? {
        guard let silo else { return nil }
        return VoiceEngine.Line(rawValue: silo.lowercased())
    }

    /// Boreal Financial and Boreal Risk Management for everyone; Keystone for Admin and Marketing sign-ins.
    var choices: [String] {
        var out = ["BF", "BI"]
        if KeystoneAccess.canUse(role: KeystoneAccess.currentRole()) { out.append("KS") }
        return out
    }
}

#if DEBUG
import Observation
import SwiftUI
import UserNotifications

/// Nur Debug-Builds: Merkt sich Token und Fehler der Registrierung, damit man den Token für einen Testversand aus
/// der Konsole kopieren kann. Im Release-Build gibt es diese Datei nicht, der Token steht dort nirgends.
@MainActor
@Observable
final class PushDebugInfo {
    static let shared = PushDebugInfo()

    /// Der Token als Hex-String, sobald `didRegisterForRemoteNotificationsWithDeviceToken` ihn geliefert hat.
    private(set) var token: String?
    /// Der Text aus `didFailToRegisterForRemoteNotificationsWithError`.
    private(set) var fehler: String?

    func tokenErhalten(_ hex: String) {
        token = hex
        fehler = nil
    }

    func registrierungFehlgeschlagen(_ text: String) {
        fehler = text
        token = nil
    }

    /// Warum es keinen Token gibt (oder `nil`, wenn es einen gibt).
    nonisolated static func grund(token: String?, fehler: String?, erlaubnis: PushErlaubnis, schalterAn: Bool) -> String? {
        if token != nil { return nil }
        if let fehler { return "Registrierung fehlgeschlagen: \(fehler)" }
        if erlaubnis == .verweigert { return "Berechtigung verweigert (iOS-Einstellungen)" }
        if !schalterAn { return "Benachrichtigungen sind in „Mehr“ ausgeschaltet; einschalten löst die Registrierung aus" }
        return "Noch nicht registriert (iOS hat noch keinen Token geliefert)"
    }
}

/// Abschnitt „Entwickler“ in „Mehr“: Umgebung, Bundle ID, Token zum Kopieren. Nur Debug.
struct PushDebugAbschnitt: View {
    @State private var info = PushDebugInfo.shared
    @State private var einstellung = PushEinstellung.shared
    @State private var erlaubnis = PushErlaubnis.offen
    @State private var kopiert = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            zeile("Umgebung", PushUmgebung.aktuell.rawValue)
            zeile("Bundle ID", Bundle.main.bundleIdentifier ?? "–")
            zeile("Erlaubnis", beschreibung(erlaubnis))
            if let token = info.token {
                zeile("Token", token)
                Button(kopiert ? "Kopiert" : "Push-Token kopieren") {
                    UIPasteboard.general.string = token
                    kopiert = true
                    Task { try? await Task.sleep(for: .seconds(2)); kopiert = false }
                }
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Color(.accent))
                .frame(minHeight: 44, alignment: .leading)
            } else if let grund = PushDebugInfo.grund(
                token: info.token, fehler: info.fehler, erlaubnis: erlaubnis, schalterAn: einstellung.istAn
            ) {
                Text(verbatim: grund)
                    .font(.footnote)
                    .foregroundStyle(Color(.textSecondary))
            }
        }
        .task { erlaubnis = await SystemBenachrichtigungsZentrum().erlaubnis() }
    }

    private func zeile(_ titel: String, _ wert: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: titel).font(.caption).foregroundStyle(Color(.textTertiary))
            Text(verbatim: wert).font(.footnote.monospaced()).foregroundStyle(Color(.textPrimary)).textSelection(.enabled)
        }
        .accessibilityElement(children: .combine)
    }

    private func beschreibung(_ erlaubnis: PushErlaubnis) -> String {
        switch erlaubnis {
        case .offen: "noch nicht gefragt"
        case .erlaubt: "erlaubt"
        case .verweigert: "verweigert"
        }
    }
}
#endif

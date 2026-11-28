import SwiftUI

/// Die Zeile „Benachrichtigungen“ mit Schalter. Einschalten fragt die Erlaubnis des Systems; Ausschalten meldet das
/// Gerät ab. Ist die Erlaubnis im System verweigert, steht darunter der Weg in die iOS-Einstellungen.
struct PushSchalter: View {
    @State private var einstellung = PushEinstellung.shared
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: Binding(
                get: { einstellung.istAn },
                set: { an in Task { an ? await einstellung.einschalten() : await einstellung.ausschalten() } }
            )) {
                Text("Mitteilungen der Uni")
                    .foregroundStyle(Color(.textPrimary))
            }
            .toggleStyle(NeutralToggleStyle())
            .frame(minHeight: 44)

            if einstellung.systemVerweigert {
                Text("Benachrichtigungen sind für die App in den iOS-Einstellungen ausgeschaltet.")
                    .font(.footnote)
                    .foregroundStyle(Color(.textSecondary))
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    Button("iOS-Einstellungen öffnen") { openURL(url) }
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Color(.accent))
                        .frame(minHeight: 44, alignment: .leading)
                }
            }
        }
        .task { await einstellung.imVordergrund() }
    }
}

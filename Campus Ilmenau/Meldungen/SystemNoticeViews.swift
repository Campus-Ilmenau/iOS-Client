import SafariServices
import SwiftUI

// MARK: - Link-Button und Safari

/// Button für `linkLabel` vom Server. Der Text ist ein fertiger String, kein Katalogschlüssel.
struct MeldungLinkButton: View {
    let titel: String
    var hervorgehoben = false
    let aktion: () -> Void

    var body: some View {
        Button(action: aktion) {
            HStack(spacing: 8) {
                Text(verbatim: titel)
                Image(systemName: "arrow.up.right")
                    .font(.footnote.weight(.bold))
                    .accessibilityHidden(true)
            }
            .font(.callout.weight(.semibold))
            .foregroundStyle(Color(hervorgehoben ? .onButtonPrimary : .onButtonSecondary))
            .padding(.horizontal, 16)
            .frame(maxWidth: hervorgehoben ? .infinity : nil, minHeight: 44)
            .background(Color(hervorgehoben ? .buttonPrimary : .buttonSecondary), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint(Text("Öffnet eine Webseite"))
    }
}

/// Zeigt eine `https`-Seite im Safari-Fenster der App.
struct SafariZiel: Identifiable, Equatable {
    let url: URL
    var id: URL { url }

    /// `nil`, wenn der Link kein gültiges `https` ist: Es wird nichts geöffnet.
    init?(_ url: URL?) {
        guard let url = HTTPSLink.url(from: url?.absoluteString) else { return nil }
        self.url = url
    }
}

private struct SafariBlatt: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController { SFSafariViewController(url: url) }
    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}

extension View {
    /// Öffnet das Ziel im Safari-Fenster der App.
    func safariBlatt(_ ziel: Binding<SafariZiel?>) -> some View {
        sheet(item: ziel) { SafariBlatt(url: $0.url).ignoresSafeArea() }
    }
}

// MARK: - Banner

/// Fester Hinweisbanner oben: kein Schließen, die App bleibt nutzbar.
struct SystemmeldungBanner: View {
    let notice: SystemNotice
    @State private var safari: SafariZiel?

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "info.circle.fill")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Color(.onBlue))
                .frame(width: 36, height: 36)
                .background(Color(.blue), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: notice.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color(.textPrimary))
                Text(verbatim: notice.body)
                    .font(.footnote)
                    .foregroundStyle(Color(.textSecondary))
                if let label = notice.linkLabel, let ziel = SafariZiel(notice.linkURL) {
                    MeldungLinkButton(titel: label) { safari = ziel }
                        .padding(.top, 4)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .background(Color(.surface), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 4)
        .background(Color(.background))
        .accessibilityElement(children: .contain)
        .safariBlatt($safari)
    }
}

// MARK: - Sperrfläche

/// Vollbild ohne Schließen. Bedienbar ist nur der Link-Button (Store-Link bei „Update erzwingen“).
struct SperrflaecheView: View {
    let titel: String
    let text: String
    var linkLabel: String?
    var linkURL: URL?
    var oeffne: (URL) -> Void = { UIApplication.shared.open($0) }

    var body: some View {
        VStack(spacing: 20) {
            Spacer(minLength: 0)
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 40, weight: .semibold))
                .foregroundStyle(Color(.textPrimary))
                .accessibilityHidden(true)
            VStack(spacing: 8) {
                Text(verbatim: titel)
                    .display(size: 28, relativeTo: .title)
                    .foregroundStyle(Color(.textPrimary))
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
                Text(verbatim: text)
                    .font(.body)
                    .foregroundStyle(Color(.textSecondary))
                    .multilineTextAlignment(.center)
            }
            if let linkLabel, let url = HTTPSLink.url(from: linkURL?.absoluteString) {
                MeldungLinkButton(titel: linkLabel, hervorgehoben: true) { oeffne(url) }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: 480)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.background))
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
    }
}

/// Inhalt des Sperr-Fensters: eine `block`-Meldung des Servers, sonst die lokale Selbstsperre.
private struct SperrInhalt: View {
    let monitor: SystemNoticeMonitor

    var body: some View {
        if let meldung = monitor.notice, meldung.mode == .block {
            SperrflaecheView(titel: meldung.title, text: meldung.body, linkLabel: meldung.linkLabel, linkURL: meldung.linkURL)
        } else {
            SperrflaecheView(
                titel: LocalizedStringResource("Der Dienst ist zurzeit nicht erreichbar").inAppSprache,
                text: LocalizedStringResource("Bitte versuche es später noch einmal.").inAppSprache
            )
        }
    }
}

/// Eigenes Fenster über allem, auch über Sheets, Popovers und der Navigation. Es hat keinen Schließen-Weg.
@MainActor
final class SperrFenster {
    private var fenster: UIWindow?

    func aktualisieren(sperrt: Bool, monitor: SystemNoticeMonitor) {
        if sperrt {
            guard fenster == nil, let szene = Self.aktiveSzene else { return }
            let fenster = UIWindow(windowScene: szene)
            fenster.windowLevel = .alert + 1
            let controller = UIHostingController(rootView: SperrInhalt(monitor: monitor))
            controller.view.accessibilityViewIsModal = true
            fenster.rootViewController = controller
            fenster.makeKeyAndVisible()
            self.fenster = fenster
            UIAccessibility.post(notification: .screenChanged, argument: controller.view)
        } else if let fenster {
            fenster.isHidden = true
            self.fenster = nil
        }
    }

    private static var aktiveSzene: UIWindowScene? {
        let szenen = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return szenen.first { $0.activationState == .foregroundActive } ?? szenen.first
    }
}

// MARK: - Vorschauen

#Preview("Banner – Light") {
    SystemmeldungBanner(notice: SystemNotice(
        mode: .banner, title: "Wartung am Samstag", body: "Die Mensa-Daten sind am Samstag kurz nicht verfügbar.",
        linkURL: URL(string: "https://campus-ilmenau.de/status"), linkLabel: "Mehr erfahren", revision: 1
    ))
    .preferredColorScheme(.light)
}

#Preview("Banner – Dark") {
    SystemmeldungBanner(notice: SystemNotice(
        mode: .banner, title: "Wartung am Samstag", body: "Die Mensa-Daten sind am Samstag kurz nicht verfügbar.",
        linkURL: nil, linkLabel: nil, revision: 1
    ))
    .preferredColorScheme(.dark)
}

#Preview("Sperre Update – Light") {
    SperrflaecheView(
        titel: "Bitte aktualisiere die App", text: "Diese Version wird nicht mehr unterstützt.",
        linkLabel: "Im App Store öffnen", linkURL: URL(string: "https://apps.apple.com/app/id0")
    )
    .preferredColorScheme(.light)
}

#Preview("Selbstsperre – Dark") {
    SperrflaecheView(titel: "Der Dienst ist zurzeit nicht erreichbar", text: "Bitte versuche es später noch einmal.")
        .preferredColorScheme(.dark)
}

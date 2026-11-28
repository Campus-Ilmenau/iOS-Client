import SwiftUI

/// Karte einer Mitteilung des Servers: Icon-Fläche, Titel, Text, optional Link-Button, ✕ zum lokalen Wegklicken.
/// `warning` ist abgesetzt: Warn-Fläche, Warn-Icon und ein gesprochenes „Warnung“.
struct MitteilungsKarte: View {
    let mitteilung: Announcement
    let onWegklicken: () -> Void
    @State private var safari: SafariZiel?

    private var istWarnung: Bool { mitteilung.severity == .warning }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: istWarnung ? "exclamationmark.triangle.fill" : "info.circle.fill")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(istWarnung ? Color(.onWarningFill) : Color(.onBlue))
                .frame(width: 36, height: 36)
                .background(
                    istWarnung ? Color(.warningFill) : Color(.blue),
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                )
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                if istWarnung {
                    Text("Warnung")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color(.textPrimary))
                }
                Text(verbatim: mitteilung.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color(.textPrimary))
                Text(verbatim: mitteilung.body)
                    .font(.footnote)
                    .foregroundStyle(Color(istWarnung ? .textPrimary : .textSecondary))
                if let label = mitteilung.linkLabel, let ziel = SafariZiel(mitteilung.linkURL) {
                    MeldungLinkButton(titel: label) { safari = ziel }
                        .padding(.top, 4)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button(action: onWegklicken) {
                Image(systemName: "xmark")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color(.textTertiary))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.trailing, -8)
            .padding(.vertical, -6)
            .accessibilityLabel("Mitteilung ausblenden")
        }
        .padding(.vertical, 12)
        .padding(.leading, 12)
        .padding(.trailing, 4)
        .background(Color(istWarnung ? .warningSoft : .surface), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .contain)
        .safariBlatt($safari)
    }
}

#Preview("Mitteilungen – Light") {
    VStack(spacing: 10) {
        MitteilungsKarte(
            mitteilung: Announcement(
                id: "ann_1", severity: .warning, title: "Mensa Ehrenberg geschlossen",
                body: "Wegen eines Wasserschadens bleibt die Mensa bis Freitag zu.",
                linkURL: URL(string: "https://example.org/mensa"), linkLabel: "Mehr erfahren"
            ), onWegklicken: {}
        )
        MitteilungsKarte(
            mitteilung: Announcement(id: "ann_2", title: "Neue Öffnungszeiten", body: "Die Bibliothek öffnet ab Montag um 8 Uhr."),
            onWegklicken: {}
        )
    }
    .padding(16)
    .background(Color(.background))
    .preferredColorScheme(.light)
}

#Preview("Mitteilungen – Dark") {
    VStack(spacing: 10) {
        MitteilungsKarte(
            mitteilung: Announcement(
                id: "ann_1", severity: .warning, title: "Mensa Ehrenberg geschlossen",
                body: "Wegen eines Wasserschadens bleibt die Mensa bis Freitag zu.",
                linkURL: URL(string: "https://example.org/mensa"), linkLabel: "Mehr erfahren"
            ), onWegklicken: {}
        )
        MitteilungsKarte(
            mitteilung: Announcement(id: "ann_2", title: "Neue Öffnungszeiten", body: "Die Bibliothek öffnet ab Montag um 8 Uhr."),
            onWegklicken: {}
        )
    }
    .padding(16)
    .background(Color(.background))
    .preferredColorScheme(.dark)
}

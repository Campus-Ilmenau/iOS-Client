import SwiftUI

/// Eine Push-Nachricht, die ankommt, während die App im Vordergrund ist. Aus `aps.alert` (Titel und Text) und
/// `link` (nur `https`) der Nachricht.
nonisolated struct InAppPush: Identifiable, Equatable, Sendable {
    let id = UUID()
    let title: String?
    let body: String?
    let link: URL?

    /// `nil`, wenn die Nachricht weder Titel noch Text hat: dann zeigt das System sein eigenes Banner.
    init?(userInfo: [AnyHashable: Any]) {
        guard let aps = userInfo["aps"] as? [String: Any] else { return nil }
        var titel: String?
        var text: String?
        if let alert = aps["alert"] as? [String: Any] {
            titel = alert["title"] as? String
            text = alert["body"] as? String
        } else if let alert = aps["alert"] as? String {
            text = alert
        }
        title = Self.bereinigt(titel)
        body = Self.bereinigt(text)
        guard title != nil || body != nil else { return nil }
        link = PushLink.url(aus: userInfo)
    }

    private static func bereinigt(_ text: String?) -> String? {
        let kurz = text?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (kurz?.isEmpty ?? true) ? nil : kurz
    }

    /// Für VoiceOver: Titel und Text zusammen.
    var vorlesetext: String { [title, body].compactMap { $0 }.joined(separator: ". ") }
}

/// Das Banner oben, wie bei Instagram: fährt von oben ein, Tippen öffnet die Nachricht (Link), nach oben Wischen oder
/// Warten schließt es. Es liegt über dem Inhalt, blockiert aber nichts darunter außer seiner eigenen Fläche.
struct InAppPushBanner: View {
    let push: InAppPush
    let onTippen: () -> Void
    let onSchliessen: () -> Void

    var body: some View {
        Button(action: onTippen) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "bell.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color(.onBlue))
                    .frame(width: 36, height: 36)
                    .background(Color(.blue), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    if let titel = push.title {
                        Text(verbatim: titel)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color(.textPrimary))
                            .lineLimit(2)
                    }
                    if let text = push.body {
                        Text(verbatim: text)
                            .font(.footnote)
                            .foregroundStyle(Color(.textSecondary))
                            .lineLimit(3)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(12)
            .frame(minHeight: 44)
            .background(Color(.surface), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Color(.separator), lineWidth: 1))
            .shadow(color: Color(.brandNight).opacity(0.18), radius: 12, x: 0, y: 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // Nach oben wischen schließt.
        .gesture(DragGesture(minimumDistance: 12).onEnded { wert in
            if wert.translation.height < -16 { onSchliessen() }
        })
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: push.vorlesetext))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(named: Text("Schließen"), onSchliessen)
        .onAppear { UIAccessibility.post(notification: .announcement, argument: push.vorlesetext) }
    }
}

#Preview("In-App-Push – Light") {
    InAppPushBanner(
        push: InAppPush(userInfo: ["aps": ["alert": ["title": "Mensa Ehrenberg geschlossen", "body": "Wegen eines Wasserschadens bleibt die Mensa bis Freitag zu."]], "link": "https://example.org"])!,
        onTippen: {}, onSchliessen: {}
    )
    .padding(12)
    .frame(maxHeight: .infinity, alignment: .top)
    .background(Color(.background))
    .preferredColorScheme(.light)
}

#Preview("In-App-Push – Dark") {
    InAppPushBanner(
        push: InAppPush(userInfo: ["aps": ["alert": "Nur ein kurzer Text"]])!,
        onTippen: {}, onSchliessen: {}
    )
    .padding(12)
    .frame(maxHeight: .infinity, alignment: .top)
    .background(Color(.background))
    .preferredColorScheme(.dark)
}

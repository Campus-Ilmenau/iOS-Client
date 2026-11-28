import Foundation

/// Das APNs-Token als Hex-String (nur `0-9a-f`, 64 bis 200 Zeichen), wie es der Server erwartet.
nonisolated enum PushToken {
    static func hex(_ daten: Data) -> String {
        daten.map { String(format: "%02x", $0) }.joined()
    }

    static func istGueltig(_ text: String) -> Bool {
        (64...200).contains(text.utf8.count) && text.utf8.allSatisfy { ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x61 && $0 <= 0x66) }
    }
}

/// Die APNs-Umgebung des Builds. Der Server wählt danach den Host (`api.sandbox.push.apple.com` oder
/// `api.push.apple.com`); ein Token der falschen Umgebung wird von Apple abgelehnt.
///
/// Die Wahl fällt zur Laufzeit am Provisioning-Profil:
/// - `embedded.mobileprovision` mit `aps-environment = development` → `sandbox` (Xcode-Builds auf dem Gerät).
/// - Profil mit `aps-environment = production` (Ad Hoc, Enterprise) → `production`.
/// - Kein Profil: TestFlight und App Store entfernen es → `production`. Ausnahme Debug-Build (z. B. Simulator, ohne
///   Profil) → `sandbox`.
nonisolated enum PushUmgebung: String, Sendable, Equatable {
    case sandbox
    case production

    static func bestimmen(profil: Data?, ohneProfil: PushUmgebung) -> PushUmgebung {
        guard let profil else { return ohneProfil }
        // Das Profil ist ein signiertes CMS-Paket; die Property List darin steht im Klartext.
        let anfang = Data("<?xml".utf8), ende = Data("</plist>".utf8)
        guard let von = profil.range(of: anfang), let bis = profil.range(of: ende, in: von.lowerBound..<profil.endIndex),
              let liste = try? PropertyListSerialization.propertyList(from: profil[von.lowerBound..<bis.upperBound], format: nil) as? [String: Any],
              let rechte = liste["Entitlements"] as? [String: Any],
              let wert = rechte["aps-environment"] as? String
        else { return ohneProfil }
        return wert == "production" ? .production : .sandbox
    }

    /// Die Umgebung dieses Builds.
    static var aktuell: PushUmgebung {
        #if DEBUG
        let ohneProfil = PushUmgebung.sandbox
        #else
        let ohneProfil = PushUmgebung.production
        #endif
        let pfad = Bundle.main.path(forResource: "embedded", ofType: "mobileprovision")
        return bestimmen(profil: pfad.flatMap { try? Data(contentsOf: URL(fileURLWithPath: $0)) }, ohneProfil: ohneProfil)
    }
}

/// Der Körper von `PUT /v1/push/devices`. Keine Nutzer- oder Personendaten, nur das Gerät.
nonisolated struct PushGeraet: Codable, Equatable, Sendable {
    var token: String
    var platform = "ios"
    var lang: String
    var appVersion: String
    var environment: String

    init(token: String, lang: AppLanguage, appVersion: String, umgebung: PushUmgebung) {
        self.token = token
        self.lang = lang.apiCode
        self.appVersion = appVersion
        self.environment = umgebung.rawValue
    }
}

/// Der Link einer Push-Nachricht (`userInfo["link"]`). Nur `https`; alles andere, auch ein fehlender Schlüssel, ergibt
/// `nil` – dann öffnet das Antippen nur die App.
nonisolated enum PushLink {
    static func url(aus userInfo: [AnyHashable: Any]) -> URL? {
        HTTPSLink.url(from: userInfo["link"] as? String)
    }
}

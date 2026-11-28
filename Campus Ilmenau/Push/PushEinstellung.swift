import Foundation
import Observation
import UIKit
import UserNotifications

/// Wie das System zu Benachrichtigungen dieser App steht.
enum PushErlaubnis: Equatable {
    /// Noch nicht gefragt.
    case offen
    case erlaubt
    case verweigert
}

/// `UNUserNotificationCenter` und `UIApplication` hinter einem Protokoll, damit der Ablauf ohne System getestet wird.
protocol BenachrichtigungsZentrum {
    func erlaubnis() async -> PushErlaubnis
    /// Fragt den Nutzer (nur Hinweis und Ton, kein Badge). `true`, wenn er zustimmt.
    func erlaubnisAnfragen() async -> Bool
    /// `registerForRemoteNotifications()`; das Token kommt danach im App-Delegate an.
    func fuerPushRegistrieren()
}

struct SystemBenachrichtigungsZentrum: BenachrichtigungsZentrum {
    func erlaubnis() async -> PushErlaubnis {
        switch await UNUserNotificationCenter.current().notificationSettings().authorizationStatus {
        case .notDetermined: .offen
        case .authorized, .provisional, .ephemeral: .erlaubt
        default: .verweigert
        }
    }

    func erlaubnisAnfragen() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
    }

    func fuerPushRegistrieren() {
        UIApplication.shared.registerForRemoteNotifications()
    }
}

/// Der Schalter „Benachrichtigungen“ in „Mehr“ und alles, was daran hängt.
///
/// Die Berechtigung wird erst gefragt, wenn der Nutzer den Schalter einschaltet. Danach meldet sich die App bei jedem
/// Start über `PushRegistrar` an. Schaltet der Nutzer aus oder entzieht das System die Erlaubnis, meldet die App das
/// Gerät ab (`DELETE`).
@MainActor
@Observable
final class PushEinstellung {
    static let shared = PushEinstellung()

    /// Der Schalter steht auf „an“.
    private(set) var istAn: Bool
    /// Das System erlaubt keine Benachrichtigungen; der Schalter kann sie nur über die iOS-Einstellungen bekommen.
    private(set) var systemVerweigert = false

    @ObservationIgnored private let zentrum: any BenachrichtigungsZentrum
    @ObservationIgnored private let registrar: PushRegistrar
    @ObservationIgnored private let speicher: PushSpeicher

    init(zentrum: (any BenachrichtigungsZentrum)? = nil, registrar: PushRegistrar? = nil, speicher: PushSpeicher = PushSpeicher()) {
        self.zentrum = zentrum ?? SystemBenachrichtigungsZentrum()
        self.registrar = registrar ?? .shared
        self.speicher = speicher
        self.istAn = speicher.istAktiv
    }

    /// Der Nutzer schaltet ein: fragt bei Bedarf die Erlaubnis und registriert sich dann für Push.
    func einschalten() async {
        var erlaubnis = await zentrum.erlaubnis()
        if erlaubnis == .offen {
            erlaubnis = await zentrum.erlaubnisAnfragen() ? .erlaubt : .verweigert
        }
        guard erlaubnis == .erlaubt else {
            systemVerweigert = true
            setze(an: false)
            return
        }
        systemVerweigert = false
        setze(an: true)
        registrar.aktivieren()
        zentrum.fuerPushRegistrieren()
    }

    /// Der Nutzer schaltet aus: Gerät abmelden.
    func ausschalten() async {
        setze(an: false)
        registrar.abmelden()
    }

    /// Beim Start: Ist der Schalter an und die Erlaubnis da, registriert die App sich neu (das Token kommt im Delegate
    /// an und löst die Meldung des Starts aus). Wurde die Erlaubnis in den iOS-Einstellungen entzogen, wird das Gerät
    /// abgemeldet und der Schalter springt auf „aus“. Eine frühere Abmeldung, die nicht durchging, wird wiederholt.
    func beimStart() async {
        registrar.offeneAbmeldungWiederholen()
        guard istAn else { return }
        let erlaubnis = await zentrum.erlaubnis()
        if erlaubnis == .erlaubt {
            registrar.aktivieren()
            zentrum.fuerPushRegistrieren()
        } else {
            await entzogen()
        }
    }

    /// Beim Wechsel in den Vordergrund: nur prüfen, ob die Erlaubnis entzogen wurde. Das meldet nichts an (kein
    /// `PUT`), damit das Rate-Limit nicht getroffen wird.
    func imVordergrund() async {
        let erlaubnis = await zentrum.erlaubnis()
        systemVerweigert = (erlaubnis == .verweigert)
        if istAn, erlaubnis != .erlaubt { await entzogen() }
    }

    private func entzogen() async {
        setze(an: false)
        registrar.abmelden()
    }

    private func setze(an: Bool) {
        istAn = an
        speicher.istAktiv = an
    }
}

import Observation
import SwiftUI
import UserNotifications

/// Was eine Push-Nachricht in der App auslöst: das Banner im Vordergrund und der Link nach dem Antippen. `RootView`
/// zeigt beides. Ein Kaltstart über die Nachricht wartet hier, bis die Oberfläche da ist.
@MainActor
@Observable
final class PushEingang {
    static let shared = PushEingang()
    /// Wie lange das Banner stehen bleibt.
    static let anzeigedauer: TimeInterval = 5

    /// Der Link der zuletzt angetippten Nachricht (Safari-Fenster der App).
    var ziel: SafariZiel?
    /// Die Nachricht, die gerade als Banner oben steht.
    private(set) var banner: InAppPush?

    @ObservationIgnored private let schlafen: (TimeInterval) async throws -> Void
    @ObservationIgnored private var ausblenden: Task<Void, Never>?

    init(schlafen: @escaping (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }) {
        self.schlafen = schlafen
    }

    /// Reagiert aufs Antippen der System-Nachricht: nur ein gültiger `https`-Link öffnet etwas, sonst öffnet sich nur die App.
    func angetippt(userInfo: [AnyHashable: Any]) {
        guard let link = PushLink.url(aus: userInfo) else { return }
        ziel = SafariZiel(link)
    }

    /// Eine Nachricht kommt im Vordergrund an: Banner oben zeigen, nach 5 s wieder weg. Eine neuere ersetzt die alte.
    func zeige(_ push: InAppPush) {
        banner = push
        ausblenden?.cancel()
        ausblenden = Task { [weak self] in
            do { try await self?.schlafen(Self.anzeigedauer) } catch { return }
            guard let self, self.banner?.id == push.id else { return }
            self.banner = nil
        }
    }

    func schliesseBanner() {
        ausblenden?.cancel()
        ausblenden = nil
        banner = nil
    }

    /// Tippen aufs Banner: schließt es und öffnet den Link, wenn die Nachricht einen (https) hat.
    func bannerAngetippt() {
        guard let push = banner else { return }
        schliesseBanner()
        if let link = push.link { ziel = SafariZiel(link) }
    }
}

/// Nimmt das Geräte-Token und die Nachrichten entgegen. Kein Badge, keine stillen Pushes.
final class CampusAppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        #if DEBUG
        // Nur Debug: Token für den Testversand aus der Admin-Konsole. Im Release-Build steht er nirgends.
        let hex = PushToken.hex(deviceToken)
        print("APNs device token: \(hex)")
        Task { @MainActor in PushDebugInfo.shared.tokenErhalten(hex) }
        #endif
        Task { @MainActor in PushRegistrar.shared.tokenErhalten(deviceToken) }
    }

    /// Ohne Token gibt es nichts zu melden. Die App bleibt still; der nächste Start versucht es erneut. Im Debug-Build
    /// stehen Fehler in der Konsole und im Abschnitt „Entwickler“ unter „Mehr“.
    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        #if DEBUG
        print("APNs registration failed: \(error)")
        Task { @MainActor in PushDebugInfo.shared.registrierungFehlgeschlagen(error.localizedDescription) }
        #endif
    }

    /// Im Vordergrund zeigt die App ein eigenes Banner oben (wie Instagram) und spielt den Ton, ohne Badge. Lässt sich
    /// die Nachricht nicht lesen (kein Titel, kein Text), zeigt das System sein Banner.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        guard let push = InAppPush(userInfo: notification.request.content.userInfo) else { return [.banner, .sound] }
        await MainActor.run { PushEingang.shared.zeige(push) }
        return [.sound]
    }

    /// Auf dem Hauptthread: Das System ruft nach dieser Methode den Completion-Handler auf und stößt dabei Snapshot und
    /// State Restoration an. Auf einem Hintergrundthread bricht UIKit dort mit „Call must be made on main thread“ ab.
    @MainActor
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        PushEingang.shared.angetippt(userInfo: response.notification.request.content.userInfo)
    }
}

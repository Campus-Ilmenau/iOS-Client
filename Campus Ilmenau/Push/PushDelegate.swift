import Observation
import SwiftUI
import UserNotifications

/// Der Link der zuletzt angetippten Push-Nachricht. `RootView` zeigt ihn im Safari-Fenster der App. Ein Kaltstart
/// über die Nachricht wartet hier, bis die Oberfläche da ist.
@MainActor
@Observable
final class PushEingang {
    static let shared = PushEingang()
    var ziel: SafariZiel?

    /// Reagiert aufs Antippen: nur ein gültiger `https`-Link öffnet etwas, sonst öffnet sich nur die App.
    func angetippt(userInfo: [AnyHashable: Any]) {
        guard let link = PushLink.url(aus: userInfo) else { return }
        ziel = SafariZiel(link)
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
        Task { @MainActor in PushRegistrar.shared.tokenErhalten(deviceToken) }
    }

    /// Ohne Token gibt es nichts zu melden. Die App bleibt still; der nächste Start versucht es erneut.
    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {}

    /// Im Vordergrund als Banner mit Ton, ohne Badge.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let userInfo = response.notification.request.content.userInfo
        await MainActor.run { PushEingang.shared.angetippt(userInfo: userInfo) }
    }
}

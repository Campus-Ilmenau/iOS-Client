//
//  Campus_IlmenauApp.swift
//  Campus Ilmenau
//
//  Created by Kai Gothe on 02.09.26.
//

import SwiftUI
import SwiftData
import WidgetKit

@main
struct Campus_IlmenauApp: App {
    /// Nimmt Geräte-Token und Push-Nachrichten entgegen.
    @UIApplicationDelegateAdaptor(CampusAppDelegate.self) private var appDelegate
    private let sprache = AppSprache.gemeinsam

    init() {
        // Texte in der gewählten Sprache (Mehr → Sprache), auch wenn sie vom Gerät abweicht.
        AppLanguage.installieren()
        // „Mensa auf der Startseite“ und Preisgruppe liegen in der App Group. Bisherige Werte kommen einmalig mit.
        AppGroup.uebernimmEinstellungenEinmalig()
        // Intents (Steuerelemente) erreichen die Navigation über denselben Router wie die Deeplinks.
        AppRouter.gemeinsam.verbinden()
        // Mensa der Startseite, Preisgruppe und Filter gehen an die Apple Watch.
        WatchVerbindung.shared.starten()
        #if DEBUG
        Self.uebernimmWidgetFotoArgumente()
        #endif
    }

    #if DEBUG
    /// Für Website-Bilder: `-WidgetUhr 11:45` (oder `aus`) stellt die Uhr der Widgets, `-WidgetFilter vegan|bio|aus`
    /// den Mensa-Filter der App. Danach laden alle Widgets neu. Nur in Debug-Builds.
    private static func uebernimmWidgetFotoArgumente() {
        let argumente = UserDefaults.standard
        var geaendert = false
        if let uhr = argumente.string(forKey: "WidgetUhr") {
            if uhr == "aus" { AppGroup.defaults.removeObject(forKey: WidgetUhr.schluessel) } else { AppGroup.defaults.set(uhr, forKey: WidgetUhr.schluessel) }
            geaendert = true
        }
        if let filter = argumente.string(forKey: "WidgetFilter") {
            switch filter {
            case "vegan": MensaFilterStore.save(MensaFilter(diet: .vegan))
            case "vegetarisch": MensaFilterStore.save(MensaFilter(diet: .vegetarisch))
            case "bio": MensaFilterStore.save(MensaFilter(onlyBio: true))
            default: MensaFilterStore.save(MensaFilter())
            }
            geaendert = true
        }
        if geaendert { WidgetCenter.shared.reloadAllTimelines() }
    }
    #endif

    var body: some Scene {
        WindowGroup {
            RootView()
                // Datum, Zeit und Zahlen in der Sprache der App, in den Schreibweisen Deutschlands.
                .environment(\.locale, sprache.aktuell.locale)
        }
        .modelContainer(for: [ThoskaBalanceRecord.self, ThoskaCardName.self])
        .commands {
            // ⌘R: Die Ansicht des gewählten Tabs lädt neu.
            CommandGroup(after: .toolbar) {
                Button("Neu laden") { AppRouter.gemeinsam.neuLaden() }
                    .keyboardShortcut("r", modifiers: .command)
            }
            // ⌘, („Einstellungen …“ im Menü der App auf dem iPad): „Mehr & Einstellungen“.
            CommandGroup(replacing: .appSettings) {
                Button("Einstellungen …") { AppRouter.gemeinsam.zeigeMehr() }
                    .keyboardShortcut(",", modifiers: .command)
            }
            // ⌘F (Menü „Bearbeiten“ auf dem iPad, Tastaturkürzel-Übersicht beim Halten von ⌘): Katalogsuche mit Cursor im Feld.
            CommandGroup(after: .textEditing) {
                Button("Im Katalog suchen") { AppRouter.gemeinsam.zeigeKatalogSuche() }
                    .keyboardShortcut("f", modifiers: .command)
            }
        }
    }
}

private struct RootView: View {
    @State private var showLaunchAnimation = true
    /// Einstellung „Darstellung“ unter „Mehr“.
    @AppStorage(AppDarstellung.schluessel) private var darstellung = AppDarstellung.system
    /// Beides liest auch das Mensa-Widget. Ändert sich eins (hier, in „Mehr“ oder durch den Knopf im Widget),
    /// laden die Mensa-Widgets neu.
    @AppStorage(AppGroup.heuteMensaSchluessel, store: AppGroup.defaults) private var heuteMensa = MensaVenue.mensaEhrenberg
    @AppStorage(AppGroup.preisgruppeSchluessel, store: AppGroup.defaults) private var preisgruppe = MensaPriceGroup.studierende

    /// Systemmeldung und Selbstsperre (`GET /v1/system-notice`), Takt nur im Vordergrund.
    @State private var systemmeldung = SystemNoticeMonitor()
    @State private var sperrFenster = SperrFenster()
    @State private var pushEingang = PushEingang.shared
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduziereBewegung

    var body: some View {
        ContentView()
            // Ein Link aus einer angetippten Push-Nachricht (nur https).
            .safariBlatt(Binding(get: { pushEingang.ziel }, set: { pushEingang.ziel = $0 }))
            // Fester Banner, nicht wegklickbar; die App bleibt nutzbar.
            .safeAreaInset(edge: .top, spacing: 0) {
                if let banner = systemmeldung.banner { SystemmeldungBanner(notice: banner) }
            }
            // Push-Nachricht im Vordergrund: Banner oben, Tippen öffnet den Link, nach oben Wischen schließt.
            .overlay(alignment: .top) {
                if let push = pushEingang.banner {
                    InAppPushBanner(push: push, onTippen: { pushEingang.bannerAngetippt() }, onSchliessen: { pushEingang.schliesseBanner() })
                        .padding(.horizontal, 12)
                        .padding(.top, 4)
                        .transition(reduziereBewegung ? .opacity : .move(edge: .top).combined(with: .opacity))
                }
            }
            .animation(reduziereBewegung ? nil : .snappy, value: pushEingang.banner)
            // Unter der Sperre ist die App für VoiceOver nicht erreichbar.
            .accessibilityHidden(systemmeldung.sperrt)
            .onChange(of: systemmeldung.sperrt, initial: true) { _, sperrt in
                sperrFenster.aktualisieren(sperrt: sperrt, monitor: systemmeldung)
            }
            .onChange(of: scenePhase, initial: true) { _, phase in
                switch phase {
                case .active:
                    systemmeldung.vordergrund()
                    // Beim Start und bei jeder Rückkehr, danach alle 60 s, solange die App im Vordergrund ist.
                    AnnouncementsStore.shared.vordergrund()
                case .background:
                    systemmeldung.hintergrund()
                    AnnouncementsStore.shared.hintergrund()
                default: break
                }
            }
            // Neue App-Sprache: die Texte der Mitteilungen kommen in der neuen Sprache vom Server.
            .onChange(of: AppSprache.gemeinsam.aktuell) { _, _ in
                Task { await AnnouncementsStore.shared.aktualisieren() }
                // Neue Sprache: das Gerät meldet sich mit `lang` neu an.
                PushRegistrar.shared.neuPruefen()
            }
            // Start: Ist Push an, registriert sich die App; das Token löst die Meldung des Starts aus.
            .task { await PushEinstellung.shared.beimStart() }
            .preferredColorScheme(darstellung.colorScheme)
            .environment(\.merkliste, BibMerklisteStore.shared)
            .launchAnimation(isPresented: $showLaunchAnimation)
            // Ein Ziel von außen, das beim Kaltstart eintraf, wartet bis hierher: erst Start-Animation, dann Ziel.
            .onChange(of: showLaunchAnimation) { _, laeuft in if !laeuft { AppRouter.gemeinsam.startBeendet() } }
            .onChange(of: heuteMensa) { _, _ in WidgetSync.shared.einstellungenGeaendert() }
            .onChange(of: preisgruppe) { _, _ in WidgetSync.shared.einstellungenGeaendert() }
    }
}

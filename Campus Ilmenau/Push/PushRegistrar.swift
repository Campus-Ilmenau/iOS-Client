import Foundation

/// Was die App lokal über ihre Push-Anmeldung merkt (Standard-`UserDefaults`, kein Konto, keine Person).
final class PushSpeicher {
    static let aktivSchluessel = "pushBenachrichtigungenAn"
    static let tokenSchluessel = "pushToken"
    static let abmeldeSchluessel = "pushAbmeldungAusstehend"

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// Der Schalter „Benachrichtigungen“ in „Mehr“. Aus, solange der Nutzer ihn nie eingeschaltet hat.
    var istAktiv: Bool {
        get { defaults.bool(forKey: Self.aktivSchluessel) }
        set { defaults.set(newValue, forKey: Self.aktivSchluessel) }
    }

    /// Das zuletzt gemeldete Token; nötig, um das Gerät später abzumelden.
    var token: String? {
        get { defaults.string(forKey: Self.tokenSchluessel) }
        set { defaults.set(newValue, forKey: Self.tokenSchluessel) }
    }

    /// Ein Token, dessen Abmeldung (`DELETE`) noch nicht geklappt hat. Der nächste Start versucht es erneut.
    var ausstehendeAbmeldung: String? {
        get { defaults.string(forKey: Self.abmeldeSchluessel) }
        set { defaults.set(newValue, forKey: Self.abmeldeSchluessel) }
    }
}

/// Meldet das Gerät beim Server an und ab.
///
/// Gemeldet wird (`PUT`):
/// - bei jedem Start, sobald das Token da ist (hält `lastSeenAt` aktuell; der Server löscht Geräte nach 270 Tagen
///   ohne Meldung),
/// - wenn sich das Token, die Sprache oder die App-Version gegenüber der letzten Meldung ändern.
/// Nicht bei jedem Wechsel in den Vordergrund und nicht in Schleifen: Meldet die App denselben Stand ein zweites Mal
/// im selben Lauf, passiert nichts (Rate-Limit: 30 Anfragen/min je IP).
///
/// Fehlschläge werden still im Hintergrund wiederholt, mit wachsendem Abstand; `429` wartet `Retry-After`. `400` und
/// `413` sind endgültig. Nichts davon blockiert die App.
@MainActor
final class PushRegistrar {
    static let shared = PushRegistrar()

    /// Wartezeiten zwischen Wiederholungen (Sekunden); danach bleibt es beim letzten Wert.
    static let wartezeiten: [TimeInterval] = [5, 15, 60, 300, 900]
    static let maxVersuche = 6
    static let standardWartezeit429: TimeInterval = 60

    private let server: any PushServer
    private let speicher: PushSpeicher
    private let sprache: () -> AppLanguage
    private let appVersion: String
    private let umgebung: PushUmgebung
    private let schlafen: (TimeInterval) async throws -> Void

    /// Nur wenn die Benachrichtigungen an sind, wird ein Token entgegengenommen und gemeldet.
    private(set) var aktiv = false
    private(set) var token: String?
    /// Der Stand, der in diesem Lauf zuletzt erfolgreich gemeldet wurde.
    private(set) var gemeldet: PushGeraet?
    private var inArbeit: PushGeraet?
    private var meldeAufgabe: Task<Void, Never>?
    private var abmeldeAufgabe: Task<Void, Never>?

    init(
        server: (any PushServer)? = nil,
        speicher: PushSpeicher = PushSpeicher(),
        sprache: @escaping () -> AppLanguage = { AppLanguage.current },
        appVersion: String = MeldungenAnfrage.appVersion,
        umgebung: PushUmgebung = .aktuell,
        schlafen: @escaping (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }
    ) {
        self.server = server ?? PushServerClient()
        self.speicher = speicher
        self.sprache = sprache
        self.appVersion = appVersion
        self.umgebung = umgebung
        self.schlafen = schlafen
    }

    // MARK: Anmelden

    /// Die Benachrichtigungen sind an und erlaubt: Ab jetzt nimmt der Registrar ein Token an.
    func aktivieren() {
        aktiv = true
    }

    /// `didRegisterForRemoteNotificationsWithDeviceToken`.
    func tokenErhalten(_ daten: Data) {
        let hex = PushToken.hex(daten)
        guard aktiv, PushToken.istGueltig(hex) else { return }
        token = hex
        speicher.token = hex
        meldenFallsNoetig()
    }

    /// Sprache oder Version haben sich geändert: nur dann geht eine neue Meldung raus.
    func neuPruefen() {
        meldenFallsNoetig()
    }

    private func meldenFallsNoetig() {
        guard aktiv, let token else { return }
        let stand = PushGeraet(token: token, lang: sprache(), appVersion: appVersion, umgebung: umgebung)
        guard stand != gemeldet, stand != inArbeit else { return }
        inArbeit = stand
        meldeAufgabe?.cancel()
        meldeAufgabe = Task { [weak self] in await self?.sende(stand) }
    }

    private func sende(_ stand: PushGeraet) async {
        var letzterFehler: PushServerFehler?
        for versuch in 0..<Self.maxVersuche {
            if let fehler = letzterFehler, !(await warte(nach: fehler, versuch: versuch - 1)) { return }
            if Task.isCancelled { return }
            do {
                try await server.melde(stand)
                gemeldet = stand
                if inArbeit == stand { inArbeit = nil }
                return
            } catch is CancellationError {
                return
            } catch let fehler as PushServerFehler {
                if case .abgelehnt = fehler { break }
                letzterFehler = fehler
            } catch {
                letzterFehler = .netz
            }
        }
        // Aufgegeben (endgültig abgelehnt oder zu oft gescheitert): der nächste Auslöser versucht es wieder.
        if inArbeit == stand { inArbeit = nil }
    }

    /// Schläft vor der nächsten Wiederholung. `false`, wenn die Aufgabe abgebrochen wurde.
    private func warte(nach fehler: PushServerFehler, versuch: Int) async -> Bool {
        let dauer: TimeInterval
        if case .rateLimit(let retryAfter) = fehler {
            dauer = max(1, retryAfter ?? Self.standardWartezeit429)
        } else {
            dauer = Self.wartezeiten[min(versuch, Self.wartezeiten.count - 1)]
        }
        do { try await schlafen(dauer) } catch { return false }
        return !Task.isCancelled
    }

    // MARK: Abmelden

    /// `DELETE`: Der Nutzer hat Benachrichtigungen in der App ausgeschaltet oder das System hat die Erlaubnis
    /// entzogen. Danach meldet der Registrar kein Token mehr, bis `aktivieren()` wieder aufgerufen wird.
    func abmelden() {
        aktiv = false
        meldeAufgabe?.cancel()
        meldeAufgabe = nil
        inArbeit = nil
        gemeldet = nil
        let zuLoeschen = token ?? speicher.token
        token = nil
        speicher.token = nil
        if let zuLoeschen { speicher.ausstehendeAbmeldung = zuLoeschen }
        starteAbmeldung()
    }

    /// Beim Start: eine frühere Abmeldung, die nicht durchging, noch einmal versuchen.
    func offeneAbmeldungWiederholen() {
        starteAbmeldung()
    }

    private func starteAbmeldung() {
        guard let zuLoeschen = speicher.ausstehendeAbmeldung, abmeldeAufgabe == nil else { return }
        abmeldeAufgabe = Task { [weak self] in
            await self?.loesche(zuLoeschen)
            self?.abmeldeAufgabe = nil
        }
    }

    private func loesche(_ token: String) async {
        var letzterFehler: PushServerFehler?
        for versuch in 0..<Self.maxVersuche {
            if let fehler = letzterFehler, !(await warte(nach: fehler, versuch: versuch - 1)) { return }
            if Task.isCancelled { return }
            do {
                try await server.meldeAb(token: token)
                if speicher.ausstehendeAbmeldung == token { speicher.ausstehendeAbmeldung = nil }
                return
            } catch is CancellationError {
                return
            } catch let fehler as PushServerFehler {
                // Das Token ist dem Server fremd oder ungültig: nichts mehr zu löschen.
                if case .abgelehnt = fehler {
                    if speicher.ausstehendeAbmeldung == token { speicher.ausstehendeAbmeldung = nil }
                    return
                }
                letzterFehler = fehler
            } catch {
                letzterFehler = .netz
            }
        }
    }

    /// Nur für Tests: wartet, bis Melde- und Abmeldeaufgabe durch sind.
    func warteAufAbschluss() async {
        await meldeAufgabe?.value
        await abmeldeAufgabe?.value
    }
}

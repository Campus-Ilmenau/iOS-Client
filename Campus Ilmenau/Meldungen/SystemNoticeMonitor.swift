import Foundation
import Network
import Observation

// MARK: - Abhängigkeiten (in Tests ersetzt)

/// Prüft, ob das Gerät überhaupt ins Internet kommt. Sie darf NICHT von Campus-Ilmenau-Diensten abhängen.
protocol InternetSonde {
    /// `true`, wenn mindestens eine Gegenstelle antwortet.
    func besteht() async -> Bool
}

/// Pfad des Betriebssystems (`NWPathMonitor`).
protocol NetzPfad {
    /// `false` nur, wenn das System keine Verbindung meldet (`unsatisfied`).
    var hatVerbindung: Bool { get }
}

/// Sonde gegen zwei fremde Gegenstellen. Bestanden, wenn EINE antwortet: `generate_204` mit Status 204 oder
/// `captive.apple.com` mit „Success“ im Body. Nur GET, ohne Nutzer- oder Gerätedaten, ohne Cookies und Cache.
struct EchteInternetSonde: InternetSonde {
    static let google = URL(string: "https://connectivitycheck.gstatic.com/generate_204")!
    static let apple = URL(string: "https://captive.apple.com/hotspot-detect.html")!

    func besteht() async -> Bool {
        await withTaskGroup(of: Bool.self) { gruppe in
            gruppe.addTask { await Self.pruefe(Self.google) { status, _ in status == 204 } }
            gruppe.addTask { await Self.pruefe(Self.apple) { status, body in status == 200 && body.contains("Success") } }
            for await bestanden in gruppe where bestanden {
                gruppe.cancelAll()
                return true
            }
            return false
        }
    }

    private nonisolated static func pruefe(_ url: URL, bestanden: @Sendable (Int, String) -> Bool) async -> Bool {
        let konfiguration = URLSessionConfiguration.ephemeral
        konfiguration.requestCachePolicy = .reloadIgnoringLocalCacheData
        konfiguration.urlCache = nil
        konfiguration.httpCookieStorage = nil
        konfiguration.httpShouldSetCookies = false
        konfiguration.timeoutIntervalForRequest = 10
        konfiguration.timeoutIntervalForResource = 10
        let session = URLSession(configuration: konfiguration)
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        guard let (daten, antwort) = try? await session.data(for: request), let http = antwort as? HTTPURLResponse else { return false }
        return bestanden(http.statusCode, String(decoding: daten.prefix(4096), as: UTF8.self))
    }
}

/// Liest den Pfad des Systems. Solange das System noch nichts gemeldet hat, gilt eine Verbindung als vorhanden.
final class SystemNetzPfad: NetzPfad, @unchecked Sendable {
    private let monitor = NWPathMonitor()
    private let sperre = NSLock()
    private var verbunden = true

    init() {
        monitor.pathUpdateHandler = { [weak self] pfad in
            guard let self else { return }
            self.sperre.lock(); defer { self.sperre.unlock() }
            self.verbunden = pfad.status != .unsatisfied
        }
        monitor.start(queue: DispatchQueue(label: "de.campus-ilmenau.netzpfad", qos: .utility))
    }

    deinit { monitor.cancel() }

    var hatVerbindung: Bool {
        sperre.lock(); defer { sperre.unlock() }
        return verbunden
    }
}

// MARK: - Zustandsmaschine

/// Fragt die Systemmeldung ab und sperrt die App, wenn der Dienst länger nicht erreichbar ist, das Internet aber
/// da ist (Selbstsperre, fail-closed). Eine Oberflächensperre, keine Sicherheitsfunktion.
///
/// - Takt nur im Vordergrund: alle 30 s, nach einem Fehlschlag alle 15 s. Im Hintergrund läuft nichts.
/// - Erfolg ist nur eine gültige 200-Antwort. Alles andere ist ein Fehlschlag.
/// - Nach einem Fehlschlag: meldet das System keine Verbindung → offline, keine Sonde, nie Sperre. Sonst Sonde
///   (höchstens alle 15 s). Besteht sie, läuft `failingSince`; nach mehr als 120 s sperrt die Selbstsperre.
///   Besteht sie nicht, ist das Gerät offline: `failingSince` wird zurückgesetzt.
/// - Eine sichtbare Sperre (Selbstsperre oder `block`) und die letzte Meldung bleiben bei Fehlschlägen und
///   offline bestehen. Nur eine gültige Antwort hebt sie auf.
/// - Beim Wechsel in den Vordergrund wird `failingSince` zurückgesetzt und zuerst abgefragt; ein alter Zeitstempel
///   allein sperrt nie.
@MainActor
@Observable
final class SystemNoticeMonitor {
    static let intervall: TimeInterval = 30
    static let wiederholung: TimeInterval = 15
    static let sondeAbstand: TimeInterval = 15
    static let sperrnach: TimeInterval = 120

    /// Die zuletzt erhaltene aktive Meldung (`banner` oder `block`); `nil`, wenn keine aktiv ist.
    private(set) var notice: SystemNotice?
    /// Die lokale Sperre „Der Dienst ist zurzeit nicht erreichbar“.
    private(set) var dienstNichtErreichbar = false
    /// Das Gerät hat zuletzt keine Verbindung (nur zur Anzeige des üblichen Offline-Hinweises, sperrt nie).
    private(set) var offline = false
    /// Seit wann die API fehlschlägt, obwohl die Sonde besteht.
    private(set) var failingSince: Date?

    /// Vollbild-Sperre aktiv (Selbstsperre oder `block`).
    var sperrt: Bool { dienstNichtErreichbar || notice?.mode == .block }
    /// Der feste Banner, solange keine Sperre darüber liegt.
    var banner: SystemNotice? { notice?.mode == .banner ? notice : nil }

    @ObservationIgnored private let abruf: any SystemNoticeAbruf
    @ObservationIgnored private let sonde: any InternetSonde
    @ObservationIgnored private let pfad: any NetzPfad
    @ObservationIgnored private let jetzt: () -> Date
    @ObservationIgnored private let schlafen: (TimeInterval) async throws -> Void
    @ObservationIgnored private var schleife: Task<Void, Never>?
    @ObservationIgnored private var letzteSonde: (zeit: Date, ergebnis: Bool)?

    init(
        abruf: (any SystemNoticeAbruf)? = nil,
        sonde: (any InternetSonde)? = nil,
        pfad: (any NetzPfad)? = nil,
        jetzt: @escaping () -> Date = { Date() },
        schlafen: @escaping (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }
    ) {
        self.abruf = abruf ?? SystemNoticeService()
        self.sonde = sonde ?? EchteInternetSonde()
        self.pfad = pfad ?? SystemNetzPfad()
        self.jetzt = jetzt
        self.schlafen = schlafen
    }

    // MARK: Takt

    /// Die App ist im Vordergrund: Zähler zurücksetzen, sofort abfragen, danach im Takt.
    func vordergrund() {
        failingSince = nil
        schleife?.cancel()
        schleife = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let warte = await self.abfragen()
                if Task.isCancelled { return }
                do { try await self.schlafen(warte) } catch { return }
            }
        }
    }

    /// Im Hintergrund läuft kein Timer.
    func hintergrund() {
        schleife?.cancel()
        schleife = nil
    }

    // MARK: Ein Durchgang

    /// Eine Abfrage samt Auswertung. Gibt die Wartezeit bis zur nächsten zurück (30 s, nach Fehlschlag 15 s).
    @discardableResult
    func abfragen() async -> TimeInterval {
        let antwort: SystemNoticeAntwort
        do {
            antwort = try await abruf.abrufen()
        } catch is CancellationError {
            return Self.wiederholung
        } catch {
            return await fehlgeschlagen()
        }
        if Task.isCancelled { return Self.intervall }

        switch antwort {
        case .inaktiv: notice = nil
        case .aktiv(let meldung): notice = meldung
        }
        failingSince = nil
        dienstNichtErreichbar = false
        offline = false
        return Self.intervall
    }

    private func fehlgeschlagen() async -> TimeInterval {
        if Task.isCancelled { return Self.wiederholung }
        guard pfad.hatVerbindung else {
            offline = true
            failingSince = nil
            return Self.wiederholung
        }
        let bestanden = await sondeBestanden()
        if Task.isCancelled { return Self.wiederholung }
        guard bestanden else {
            offline = true
            failingSince = nil
            return Self.wiederholung
        }
        offline = false
        let jetzt = jetzt()
        if failingSince == nil { failingSince = jetzt }
        if let seit = failingSince, jetzt.timeIntervalSince(seit) > Self.sperrnach {
            dienstNichtErreichbar = true
        }
        return Self.wiederholung
    }

    /// Höchstens eine Sonde alle 15 s; dazwischen gilt das letzte Ergebnis.
    private func sondeBestanden() async -> Bool {
        let jetzt = jetzt()
        if let letzte = letzteSonde, jetzt.timeIntervalSince(letzte.zeit) < Self.sondeAbstand { return letzte.ergebnis }
        let ergebnis = await sonde.besteht()
        letzteSonde = (jetzt, ergebnis)
        return ergebnis
    }
}

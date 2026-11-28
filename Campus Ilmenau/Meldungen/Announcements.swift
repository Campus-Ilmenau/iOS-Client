import Foundation
import Observation
import os

/// Eine Mitteilung des Servers (`GET /v1/announcements`).
nonisolated struct Announcement: Identifiable, Equatable, Sendable, Decodable {
    enum Severity: String, Sendable {
        case info
        case warning
    }

    let id: String
    let severity: Severity
    let title: String
    let body: String
    /// Nur `https`; sonst `nil`.
    let linkURL: URL?
    let linkLabel: String?
    let revision: Int
    let startsAt: Date?
    let endsAt: Date?

    init(
        id: String, severity: Severity = .info, title: String, body: String,
        linkURL: URL? = nil, linkLabel: String? = nil, revision: Int = 1, startsAt: Date? = nil, endsAt: Date? = nil
    ) {
        self.id = id
        self.severity = severity
        self.title = title
        self.body = body
        self.linkURL = linkURL
        self.linkLabel = linkLabel
        self.revision = revision
        self.startsAt = startsAt
        self.endsAt = endsAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, severity, title, body, linkUrl, linkLabel, revision, startsAt, endsAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        // Eine unbekannte Stufe ist kein Fehler: sie wird wie `info` gezeigt.
        severity = Severity(rawValue: (try? container.decode(String.self, forKey: .severity)) ?? "") ?? .info
        title = try container.decode(String.self, forKey: .title)
        body = try container.decode(String.self, forKey: .body)
        revision = try container.decode(Int.self, forKey: .revision)
        startsAt = (try? container.decodeIfPresent(Date.self, forKey: .startsAt)) ?? nil
        endsAt = (try? container.decodeIfPresent(Date.self, forKey: .endsAt)) ?? nil
        // Ein Link braucht https und eine Beschriftung.
        let url = HTTPSLink.url(from: (try? container.decodeIfPresent(String.self, forKey: .linkUrl)) ?? nil)
        let label = (try? container.decodeIfPresent(String.self, forKey: .linkLabel)) ?? nil
        let hatLink = url != nil && !(label ?? "").isEmpty
        linkURL = hatLink ? url : nil
        linkLabel = hatLink ? label : nil
    }
}

private nonisolated struct AnnouncementListe: Decodable {
    let object: String
    let data: [Announcement]
}

/// Holt die Mitteilungen. Hinter einem Protokoll, damit der Store ohne Netz getestet wird.
protocol AnnouncementsAbruf {
    /// Wirft bei jedem Fehlschlag. Die Reihenfolge ist die des Servers.
    func abrufen() async throws -> [Announcement]
}

/// `GET /v1/announcements?platform=ios&appVersion=…&lang=…`. Der Server filtert nach Plattform, Version und Sprache;
/// die App filtert nichts selbst und paginiert nicht.
final class AnnouncementsService: AnnouncementsAbruf {
    static let frist: TimeInterval = 10

    private let baseURL: String
    private let session: URLSession
    private let appVersion: String
    private let sprache: () -> AppLanguage

    init(
        baseURL: String = APIUmgebung.baseURL,
        session: URLSession = .shared,
        appVersion: String = MeldungenAnfrage.appVersion,
        sprache: @escaping () -> AppLanguage = { AppLanguage.current }
    ) {
        self.baseURL = baseURL
        self.session = session
        self.appVersion = appVersion
        self.sprache = sprache
    }

    func abrufen() async throws -> [Announcement] {
        guard let url = MeldungenAnfrage.url(baseURL: baseURL, path: "/v1/announcements", appVersion: appVersion, sprache: sprache()) else {
            throw MeldungenFehler.ungueltigeURL
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: Self.frist)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let (daten, http) = try await session.meldungenDaten(fuer: request, frist: Self.frist)
        guard http.statusCode == 200 else { throw MeldungenFehler.status(http.statusCode) }
        do {
            let liste = try APIHilfen.decoder.decode(AnnouncementListe.self, from: daten)
            guard liste.object == "list" else { throw MeldungenFehler.ungueltigerInhalt }
            return liste.data
        } catch {
            throw MeldungenFehler.ungueltigerInhalt
        }
    }
}

/// Die Mitteilungen der App und was der Nutzer davon weggeklickt hat.
///
/// - Abfrage beim Start und beim Wechsel in den Vordergrund, danach im Vordergrund alle 60 s (`vordergrund()`),
///   nie öfter (eine neue App-Sprache ist eine andere Anfrage und darf sofort laden). Im Hintergrund läuft nichts.
/// - Fehlschläge sind unkritisch: die zuletzt bekannte Liste bleibt, es gibt keine Fehleranzeige und keine Sperre.
/// - Wegklicken ist rein lokal und merkt sich `id` und `revision`. Ändert sich die `revision`, erscheint die
///   Mitteilung wieder. Nach jeder erfolgreichen Antwort verfallen gemerkte IDs, die nicht mehr in der Liste stehen.
///   Der Server erfährt davon nichts.
@MainActor
@Observable
final class AnnouncementsStore {
    static let shared = AnnouncementsStore()
    static let mindestAbstand: TimeInterval = 60
    static let maxEintraege = 20
    static let schluessel = "mitteilungenWeggeklickt"
    private static let log = Logger(subsystem: "de.kai-gothe.Campus-Ilmenau", category: "Mitteilungen")

    /// Die zuletzt erhaltene Liste, höchstens 20 Einträge, in der Reihenfolge des Servers.
    private(set) var geladene: [Announcement] = []
    /// `id` → `revision` der weggeklickten Mitteilungen.
    private(set) var weggeklickt: [String: Int]

    /// Was angezeigt wird: die geladene Liste ohne die weggeklickten (gleiche `id` UND `revision`).
    var sichtbar: [Announcement] {
        geladene.filter { weggeklickt[$0.id] != $0.revision }
    }

    @ObservationIgnored private let abruf: any AnnouncementsAbruf
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let jetzt: () -> Date
    @ObservationIgnored private let sprache: () -> AppLanguage
    @ObservationIgnored private let schlafen: (TimeInterval) async throws -> Void
    @ObservationIgnored private var schleife: Task<Void, Never>?
    @ObservationIgnored private var letzterVersuch: Date?
    @ObservationIgnored private var letzteSprache: AppLanguage?
    @ObservationIgnored private var laedt = false

    init(
        abruf: (any AnnouncementsAbruf)? = nil,
        defaults: UserDefaults = .standard,
        jetzt: @escaping () -> Date = { Date() },
        sprache: @escaping () -> AppLanguage = { AppLanguage.current },
        schlafen: @escaping (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }
    ) {
        self.schlafen = schlafen
        self.abruf = abruf ?? AnnouncementsService()
        self.defaults = defaults
        self.jetzt = jetzt
        self.sprache = sprache
        self.weggeklickt = (defaults.dictionary(forKey: Self.schluessel) as? [String: Int]) ?? [:]
    }

    /// Die App ist im Vordergrund: sofort laden (wenn die letzte Abfrage mindestens 60 s her ist), danach alle 60 s,
    /// solange die App im Vordergrund bleibt. Eine neu freigegebene Mitteilung erscheint so auch, ohne dass die App
    /// neu startet.
    func vordergrund() {
        schleife?.cancel()
        schleife = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.aktualisieren()
                if Task.isCancelled { return }
                do { try await self.schlafen(Self.mindestAbstand) } catch { return }
            }
        }
    }

    /// Im Hintergrund läuft kein Timer.
    func hintergrund() {
        schleife?.cancel()
        schleife = nil
    }

    /// Lädt die Liste, wenn die letzte Abfrage mindestens 60 s her ist. Fehlschläge bleiben still.
    func aktualisieren() async {
        guard !laedt else { return }
        let aktuelleSprache = sprache()
        let zeit = jetzt()
        if let letzter = letzterVersuch, letzteSprache == aktuelleSprache, zeit.timeIntervalSince(letzter) < Self.mindestAbstand {
            return
        }
        laedt = true
        defer { laedt = false }
        letzterVersuch = zeit
        letzteSprache = aktuelleSprache

        do {
            let liste = try await abruf.abrufen()
            geladene = Array(liste.prefix(Self.maxEintraege))
            raeumeAuf()
        } catch {
            // Abbruch zählt nicht als Versuch; sonst bleibt die letzte Liste stehen, kein Fehler, keine Sperre.
            if error is CancellationError { letzterVersuch = nil }
            // Für die Nutzer unsichtbar, für die Diagnose nicht: z. B. 404 der Produktiv-API, solange sie die Route nicht hat.
            Self.log.notice("Mitteilungen nicht geladen: \(String(describing: error), privacy: .public)")
        }
    }

    /// Blendet die Mitteilung in dieser `revision` lokal aus.
    func wegklicken(_ mitteilung: Announcement) {
        weggeklickt[mitteilung.id] = mitteilung.revision
        speichern()
    }

    /// Vergisst gemerkte IDs, die in der Antwort nicht mehr vorkommen.
    private func raeumeAuf() {
        let ids = Set(geladene.map(\.id))
        let bereinigt = weggeklickt.filter { ids.contains($0.key) }
        guard bereinigt.count != weggeklickt.count else { return }
        weggeklickt = bereinigt
        speichern()
    }

    private func speichern() {
        defaults.set(weggeklickt, forKey: Self.schluessel)
    }
}

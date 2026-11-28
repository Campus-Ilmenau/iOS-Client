import Foundation

/// Eine aktive Systemmeldung des Servers (`GET /v1/system-notice`).
nonisolated struct SystemNotice: Equatable, Sendable {
    enum Mode: String, Sendable {
        /// Fester Hinweis, die App bleibt nutzbar.
        case banner
        /// Vollbild ohne Schließen; „Update erzwingen“ ist ein `block` mit Store-Link.
        case block
    }

    let mode: Mode
    let title: String
    let body: String
    /// Nur `https`; sonst `nil`, auch wenn der Server etwas anderes schickt.
    let linkURL: URL?
    let linkLabel: String?
    let revision: Int?
}

/// Gültige Antwort auf `GET /v1/system-notice`. Strikt: Ist das Format verletzt, wirft das Dekodieren, und die
/// Abfrage zählt als Fehlschlag. Unbekannte Zusatzfelder werden ignoriert.
nonisolated enum SystemNoticeAntwort: Equatable, Sendable, Decodable {
    case inaktiv
    case aktiv(SystemNotice)

    private enum CodingKeys: String, CodingKey {
        case object, active, mode, title, body, linkUrl, linkLabel, revision
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        guard try container.decode(String.self, forKey: .object) == "system_notice" else {
            throw DecodingError.dataCorruptedError(forKey: .object, in: container, debugDescription: "object ist nicht system_notice")
        }
        guard try container.decode(Bool.self, forKey: .active) else {
            self = .inaktiv
            return
        }
        guard let mode = SystemNotice.Mode(rawValue: try container.decode(String.self, forKey: .mode)) else {
            throw DecodingError.dataCorruptedError(forKey: .mode, in: container, debugDescription: "Unbekannter mode")
        }
        let title = try container.decode(String.self, forKey: .title)
        let body = try container.decode(String.self, forKey: .body)
        // Ein Link braucht https und eine Beschriftung; sonst gibt es keinen Link-Button.
        let linkText = (try? container.decodeIfPresent(String.self, forKey: .linkUrl)) ?? nil
        let label = (try? container.decodeIfPresent(String.self, forKey: .linkLabel)) ?? nil
        let url = HTTPSLink.url(from: linkText)
        let hatLink = url != nil && !(label ?? "").isEmpty
        self = .aktiv(SystemNotice(
            mode: mode,
            title: title,
            body: body,
            linkURL: hatLink ? url : nil,
            linkLabel: hatLink ? label : nil,
            revision: (try? container.decodeIfPresent(Int.self, forKey: .revision)) ?? nil
        ))
    }
}

/// Holt die Systemmeldung. Hinter einem Protokoll, damit die Zustandsmaschine ohne Netz getestet wird.
protocol SystemNoticeAbruf {
    /// Wirft bei jedem Fehlschlag (Verbindung, Frist, Status ≠ 200, ungültiger Inhalt).
    func abrufen() async throws -> SystemNoticeAntwort
}

/// `GET /v1/system-notice?platform=ios&appVersion=…&lang=…`. Erfolg ist nur eine gültige 200-Antwort; ein
/// zwischengespeicherter Treffer darf keinen Erfolg vortäuschen (`reloadIgnoringLocalCacheData`).
final class SystemNoticeService: SystemNoticeAbruf {
    static let frist: TimeInterval = 10

    private let baseURL: String
    private let session: URLSession
    private let appVersion: String
    private let frist: TimeInterval
    private let sprache: () -> AppLanguage

    init(
        baseURL: String = APIUmgebung.baseURL,
        session: URLSession = .shared,
        appVersion: String = MeldungenAnfrage.appVersion,
        frist: TimeInterval = SystemNoticeService.frist,
        sprache: @escaping () -> AppLanguage = { AppLanguage.current }
    ) {
        self.baseURL = baseURL
        self.session = session
        self.appVersion = appVersion
        self.frist = frist
        self.sprache = sprache
    }

    func abrufen() async throws -> SystemNoticeAntwort {
        guard let url = MeldungenAnfrage.url(baseURL: baseURL, path: "/v1/system-notice", appVersion: appVersion, sprache: sprache()) else {
            throw MeldungenFehler.ungueltigeURL
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: frist)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let (daten, http) = try await session.meldungenDaten(fuer: request, frist: frist)
        guard http.statusCode == 200 else { throw MeldungenFehler.status(http.statusCode) }
        do {
            return try JSONDecoder().decode(SystemNoticeAntwort.self, from: daten)
        } catch {
            throw MeldungenFehler.ungueltigerInhalt
        }
    }
}

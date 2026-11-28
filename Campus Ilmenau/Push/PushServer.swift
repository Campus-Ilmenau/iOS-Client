import Foundation

/// Fehler der Push-Routen. `400` und `413` sind endgültig (Wiederholen hilft nicht), `429` nennt eine Wartezeit.
enum PushServerFehler: Error, Equatable {
    case ungueltigeURL
    case abgelehnt(status: Int)
    case rateLimit(retryAfter: TimeInterval?)
    case status(Int)
    case netz
}

/// Die zwei Routen unter `/v1/push/devices`. Hinter einem Protokoll, damit Registrierung und Abmeldung ohne Netz
/// getestet werden.
protocol PushServer {
    /// `PUT`: legt das Gerät an oder aktualisiert es (idempotent), Antwort `204`.
    func melde(_ geraet: PushGeraet) async throws
    /// `DELETE` mit `{ "token": … }`, Antwort `204`.
    func meldeAb(token: String) async throws
}

/// URLSession-Umsetzung. Kein Konto, keine Anmeldung, kein Cookie.
final class PushServerClient: PushServer {
    static let frist: TimeInterval = 15

    private let baseURL: String
    private let session: URLSession

    init(baseURL: String = APIUmgebung.baseURL, session: URLSession = .shared) {
        self.baseURL = baseURL
        self.session = session
    }

    func melde(_ geraet: PushGeraet) async throws {
        try await sende(methode: "PUT", koerper: JSONEncoder.sortiert.encode(geraet))
    }

    func meldeAb(token: String) async throws {
        try await sende(methode: "DELETE", koerper: JSONEncoder.sortiert.encode(["token": token]))
    }

    private func sende(methode: String, koerper: Data) async throws {
        guard let url = APIHilfen.buildURL(baseURL: baseURL, path: "/v1/push/devices", queryItems: []) else {
            throw PushServerFehler.ungueltigeURL
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: Self.frist)
        request.httpMethod = methode
        request.httpBody = koerper
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpShouldHandleCookies = false

        let http: HTTPURLResponse
        do {
            (_, http) = try await session.meldungenDaten(fuer: request, frist: Self.frist)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw PushServerFehler.netz
        }
        switch http.statusCode {
        case 204: return
        case 400, 413: throw PushServerFehler.abgelehnt(status: http.statusCode)
        case 429: throw PushServerFehler.rateLimit(retryAfter: http.value(forHTTPHeaderField: "Retry-After").flatMap { TimeInterval($0) })
        default: throw PushServerFehler.status(http.statusCode)
        }
    }
}

private extension JSONEncoder {
    static var sortiert: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }
}

import Foundation

/// Links aus Meldungen, Mitteilungen und Pushes sind nur `https://`. Alles andere wird nie geöffnet.
nonisolated enum HTTPSLink {
    /// Die URL, wenn `text` eine gültige `https`-Adresse mit Host ist, sonst `nil`.
    static func url(from text: String?) -> URL? {
        guard let text else { return nil }
        let bereinigt = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: bereinigt), url.scheme?.lowercased() == "https",
              let host = url.host(), !host.isEmpty else { return nil }
        return url
    }
}

/// Gemeinsame Query-Parameter der Meldungs-Endpunkte (`system-notice`, `announcements`). Der Server entscheidet
/// anhand von Plattform, Version und Sprache, ob etwas auf das Gerät zutrifft; die App filtert nichts selbst.
nonisolated enum MeldungenAnfrage {
    static let plattform = "ios"

    /// `CFBundleShortVersionString`, z. B. `1.4.2`.
    static var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    static func url(baseURL: String, path: String, appVersion: String, sprache: AppLanguage) -> URL? {
        APIHilfen.buildURL(baseURL: baseURL, path: path, queryItems: [
            URLQueryItem(name: "platform", value: plattform),
            URLQueryItem(name: "appVersion", value: appVersion),
            URLQueryItem(name: "lang", value: sprache.apiCode)
        ])
    }
}

/// Fehler der Meldungs-Endpunkte. Für die Selbstsperre zählt nur, ob eine Abfrage gültig war.
enum MeldungenFehler: Error {
    case ungueltigeURL
    case keineHTTPAntwort
    case status(Int)
    case ungueltigerInhalt
    case zeitueberschreitung
    case netz(Error)
}

extension URLSession {
    /// Eine GET-Abfrage mit Gesamtfrist (`timeoutInterval` allein wäre nur eine Leerlauf-Frist). Abbruch bleibt
    /// `CancellationError`, alles andere wird zu `MeldungenFehler`.
    func meldungenDaten(fuer request: URLRequest, frist: TimeInterval) async throws -> (Data, HTTPURLResponse) {
        do {
            return try await withThrowingTaskGroup(of: (Data, HTTPURLResponse).self) { gruppe in
                gruppe.addTask {
                    let (daten, antwort) = try await self.data(for: request)
                    guard let http = antwort as? HTTPURLResponse else { throw MeldungenFehler.keineHTTPAntwort }
                    return (daten, http)
                }
                gruppe.addTask {
                    try await Task.sleep(for: .seconds(frist))
                    throw MeldungenFehler.zeitueberschreitung
                }
                defer { gruppe.cancelAll() }
                guard let ergebnis = try await gruppe.next() else { throw MeldungenFehler.zeitueberschreitung }
                return ergebnis
            }
        } catch let fehler as MeldungenFehler {
            throw fehler
        } catch is CancellationError {
            throw CancellationError()
        } catch let fehler as URLError where fehler.code == .cancelled {
            throw CancellationError()
        } catch {
            throw MeldungenFehler.netz(error)
        }
    }
}

import Foundation
import Testing
@testable import Campus_Ilmenau

// MARK: - Stub für das Netzwerk

/// Antwortet je Host mit fester Antwort, hängt (Timeout) oder bricht mit einem Verbindungsfehler ab, und merkt sich
/// die letzte Anfrage. Jeder Test nutzt einen eigenen Host.
final class MeldungenStubProtocol: URLProtocol, @unchecked Sendable {
    enum Verhalten {
        case antwort(status: Int, body: Data, headers: [String: String] = [:])
        case haengt
        case verbindungsfehler
    }

    private static let sperre = NSLock()
    nonisolated(unsafe) private static var verhalten: [String: Verhalten] = [:]
    nonisolated(unsafe) private static var anfragen: [String: [URLRequest]] = [:]
    nonisolated(unsafe) private static var koerper: [String: [Data]] = [:]

    static func setze(_ wert: Verhalten, host: String) {
        sperre.lock(); defer { sperre.unlock() }
        verhalten[host] = wert
    }

    static func anfragen(host: String) -> [URLRequest] {
        sperre.lock(); defer { sperre.unlock() }
        return anfragen[host] ?? []
    }

    /// Die Körper der Anfragen an den Host (URLSession reicht sie als Stream durch).
    static func koerper(host: String) -> [Data] {
        sperre.lock(); defer { sperre.unlock() }
        return koerper[host] ?? []
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    private func koerperLesen() -> Data {
        if let daten = request.httpBody { return daten }
        guard let strom = request.httpBodyStream else { return Data() }
        strom.open(); defer { strom.close() }
        var daten = Data()
        var puffer = [UInt8](repeating: 0, count: 4096)
        while strom.hasBytesAvailable {
            let gelesen = strom.read(&puffer, maxLength: puffer.count)
            if gelesen <= 0 { break }
            daten.append(puffer, count: gelesen)
        }
        return daten
    }

    override func startLoading() {
        guard let url = request.url, let host = url.host else { return }
        let inhalt = koerperLesen()
        Self.sperre.lock()
        Self.anfragen[host, default: []].append(request)
        Self.koerper[host, default: []].append(inhalt)
        let wert = Self.verhalten[host] ?? .verbindungsfehler
        Self.sperre.unlock()
        switch wert {
        case .haengt:
            break
        case .verbindungsfehler:
            client?.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost))
        case .antwort(let status, let body, let kopf):
            let antwort = HTTPURLResponse(
                url: url, statusCode: status, httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "application/json"].merging(kopf) { $1 }
            )!
            client?.urlProtocol(self, didReceive: antwort, cacheStoragePolicy: .allowed)
            client?.urlProtocol(self, didLoad: body)
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    override func stopLoading() {}
}

// MARK: - Fakes für die Zustandsmaschine

@MainActor
final class FakeAbruf: SystemNoticeAbruf {
    struct Ausfall: Error {}
    var ergebnisse: [Result<SystemNoticeAntwort, Error>] = []
    var standard: Result<SystemNoticeAntwort, Error> = .failure(Ausfall())
    private(set) var aufrufe = 0

    func abrufen() async throws -> SystemNoticeAntwort {
        aufrufe += 1
        let ergebnis = ergebnisse.isEmpty ? standard : ergebnisse.removeFirst()
        return try ergebnis.get()
    }
}

@MainActor
final class FakeSonde: InternetSonde {
    var bestanden = true
    private(set) var aufrufe = 0
    func besteht() async -> Bool {
        aufrufe += 1
        return bestanden
    }
}

@MainActor
final class FakePfad: NetzPfad {
    var hatVerbindung = true
}

@MainActor
final class FakeUhr {
    var jetzt = Date(timeIntervalSince1970: 1_800_000_000)
    func weiter(_ sekunden: TimeInterval) { jetzt = jetzt.addingTimeInterval(sekunden) }
}

private let bannerMeldung = SystemNotice(mode: .banner, title: "Wartung", body: "Kurz offline.", linkURL: nil, linkLabel: nil, revision: 1)
private let sperrMeldung = SystemNotice(
    mode: .block, title: "Update nötig", body: "Bitte aktualisieren.",
    linkURL: URL(string: "https://apps.apple.com/app/id1"), linkLabel: "App Store", revision: 2
)

// MARK: - Dienst: Erfolg und Fehlschlag

@MainActor
struct SystemNoticeServiceTests {
    private func service(_ verhalten: MeldungenStubProtocol.Verhalten, frist: TimeInterval = 10, host: String = "n-\(UUID().uuidString.lowercased()).test")
        -> (SystemNoticeService, String) {
        MeldungenStubProtocol.setze(verhalten, host: host)
        let konfiguration = URLSessionConfiguration.ephemeral
        konfiguration.protocolClasses = [MeldungenStubProtocol.self]
        let service = SystemNoticeService(
            baseURL: "https://\(host)/develop", session: URLSession(configuration: konfiguration),
            appVersion: "1.4.2", frist: frist, sprache: { .en }
        )
        return (service, host)
    }

    private func json(_ text: String, status: Int = 200) -> MeldungenStubProtocol.Verhalten {
        .antwort(status: status, body: Data(text.utf8))
    }

    private func schlaegtFehl(_ verhalten: MeldungenStubProtocol.Verhalten, frist: TimeInterval = 10) async -> Bool {
        let (service, _) = service(verhalten, frist: frist)
        do { _ = try await service.abrufen(); return false } catch { return true }
    }

    @Test func inactiveIsValid() async throws {
        let (service, _) = service(json(#"{"object":"system_notice","active":false}"#))
        #expect(try await service.abrufen() == .inaktiv)
    }

    @Test func activeBannerDecodesAndIgnoresExtraFields() async throws {
        let (service, _) = service(json("""
        {"object":"system_notice","active":true,"mode":"banner","title":"Wartung","body":"Kurz offline.",
         "linkUrl":"https://example.org/status","linkLabel":"Mehr","revision":4,"updatedAt":"2026-11-25T10:00:00.000Z","neu":{"x":1}}
        """))
        guard case .aktiv(let meldung) = try await service.abrufen() else { Issue.record("Nicht aktiv"); return }
        #expect(meldung.mode == .banner)
        #expect(meldung.title == "Wartung")
        #expect(meldung.linkURL == URL(string: "https://example.org/status"))
        #expect(meldung.linkLabel == "Mehr")
        #expect(meldung.revision == 4)
    }

    @Test func blockWithNullLinkHasNoLink() async throws {
        let (service, _) = service(json(#"{"object":"system_notice","active":true,"mode":"block","title":"T","body":"B","linkUrl":null,"linkLabel":null}"#))
        guard case .aktiv(let meldung) = try await service.abrufen() else { Issue.record("Nicht aktiv"); return }
        #expect(meldung.mode == .block)
        #expect(meldung.linkURL == nil)
    }

    @Test func nonHTTPSLinkIsDropped() async throws {
        for link in ["http://example.org", "javascript:alert(1)", "itms-apps://apps.apple.com/app/id1", "https://"] {
            let (service, _) = service(json(#"{"object":"system_notice","active":true,"mode":"block","title":"T","body":"B","linkUrl":"\#(link)","linkLabel":"Los"}"#))
            guard case .aktiv(let meldung) = try await service.abrufen() else { Issue.record("Nicht aktiv"); return }
            #expect(meldung.linkURL == nil, "\(link)")
            #expect(meldung.linkLabel == nil, "\(link)")
        }
    }

    @Test func requestUsesQueryAndIgnoresLocalCache() async throws {
        let (service, host) = service(json(#"{"object":"system_notice","active":false}"#))
        _ = try await service.abrufen()
        let anfrage = try #require(MeldungenStubProtocol.anfragen(host: host).first)
        #expect(anfrage.url?.path == "/develop/v1/system-notice")
        #expect(anfrage.url?.query == "platform=ios&appVersion=1.4.2&lang=en")
        #expect(anfrage.cachePolicy == .reloadIgnoringLocalCacheData)
        #expect(anfrage.httpMethod == "GET")
    }

    @Test func timeoutIsAFailure() async {
        #expect(await schlaegtFehl(.haengt, frist: 0.2))
    }

    @Test func connectionErrorIsAFailure() async {
        #expect(await schlaegtFehl(.verbindungsfehler))
    }

    @Test func serverErrorIsAFailure() async {
        #expect(await schlaegtFehl(json(#"{"error":{"code":"x"}}"#, status: 503)))
        #expect(await schlaegtFehl(json(#"{"object":"system_notice","active":false}"#, status: 500)))
    }

    @Test func clientErrorIsAFailure() async {
        #expect(await schlaegtFehl(json(#"{"error":{"code":"invalid_parameter"}}"#, status: 400)))
        #expect(await schlaegtFehl(json(#"{"object":"system_notice","active":false}"#, status: 404)))
    }

    @Test func non200SuccessStatusIsAFailure() async {
        #expect(await schlaegtFehl(json(#"{"object":"system_notice","active":false}"#, status: 204)))
    }

    @Test func brokenJSONIsAFailure() async {
        #expect(await schlaegtFehl(json("<html>Captive Portal</html>")))
        #expect(await schlaegtFehl(json("")))
    }

    @Test func activeWithoutModeIsAFailure() async {
        #expect(await schlaegtFehl(json(#"{"object":"system_notice","active":true,"title":"T","body":"B"}"#)))
    }

    @Test func activeWithUnknownModeOrMissingTextIsAFailure() async {
        #expect(await schlaegtFehl(json(#"{"object":"system_notice","active":true,"mode":"modal","title":"T","body":"B"}"#)))
        #expect(await schlaegtFehl(json(#"{"object":"system_notice","active":true,"mode":"banner","body":"B"}"#)))
        #expect(await schlaegtFehl(json(#"{"object":"system_notice","active":true,"mode":"banner","title":"T"}"#)))
    }

    @Test func wrongObjectOrActiveTypeIsAFailure() async {
        #expect(await schlaegtFehl(json(#"{"object":"list","active":false}"#)))
        #expect(await schlaegtFehl(json(#"{"active":false}"#)))
        #expect(await schlaegtFehl(json(#"{"object":"system_notice","active":"false"}"#)))
        #expect(await schlaegtFehl(json(#"{"object":"system_notice"}"#)))
    }
}

// MARK: - Links

struct HTTPSLinkTests {
    @Test func onlyHTTPSWithHostIsAccepted() {
        #expect(HTTPSLink.url(from: "https://example.org/a?b=1") != nil)
        #expect(HTTPSLink.url(from: "HTTPS://example.org") != nil)
        #expect(HTTPSLink.url(from: "http://example.org") == nil)
        #expect(HTTPSLink.url(from: "javascript:alert(1)") == nil)
        #expect(HTTPSLink.url(from: "campusilmenau://heute") == nil)
        #expect(HTTPSLink.url(from: "https:///pfad") == nil)
        #expect(HTTPSLink.url(from: "") == nil)
        #expect(HTTPSLink.url(from: nil) == nil)
        #expect(SafariZiel(URL(string: "http://example.org")) == nil)
        #expect(SafariZiel(URL(string: "https://example.org")) != nil)
    }
}

// MARK: - Zustandsmaschine

@MainActor
struct SystemNoticeMonitorTests {
    let abruf = FakeAbruf()
    let sonde = FakeSonde()
    let pfad = FakePfad()
    let uhr = FakeUhr()
    let wartezeiten = Wartezeiten()

    @MainActor
    final class Wartezeiten {
        var werte: [TimeInterval] = []
        var grenze = 4
    }

    private func monitor() -> SystemNoticeMonitor {
        let wartezeiten = wartezeiten
        return SystemNoticeMonitor(
            abruf: abruf, sonde: sonde, pfad: pfad, jetzt: { [uhr] in uhr.jetzt },
            schlafen: { sekunden in
                // Kein echtes Warten: merken und nach `grenze` Durchgängen beenden.
                await MainActor.run { wartezeiten.werte.append(sekunden) }
                if await MainActor.run(body: { wartezeiten.werte.count >= wartezeiten.grenze }) { throw CancellationError() }
                await Task.yield()
            }
        )
    }

    // MARK: Erfolg, Takt

    @Test func validResponseShowsNoticeAndWaits30Seconds() async {
        let monitor = monitor()
        abruf.ergebnisse = [.success(.aktiv(bannerMeldung))]
        #expect(await monitor.abfragen() == 30)
        #expect(monitor.notice == bannerMeldung)
        #expect(monitor.banner == bannerMeldung)
        #expect(!monitor.sperrt)
        #expect(sonde.aufrufe == 0)
    }

    @Test func failureWaits15Seconds() async {
        let monitor = monitor()
        #expect(await monitor.abfragen() == 15)
    }

    @Test func loopUses30SecondsAfterSuccessAnd15AfterFailure() async {
        let monitor = monitor()
        wartezeiten.grenze = 4
        abruf.ergebnisse = [.success(.inaktiv), .failure(FakeAbruf.Ausfall()), .failure(FakeAbruf.Ausfall()), .success(.inaktiv)]
        monitor.vordergrund()
        for _ in 0..<200 where wartezeiten.werte.count < 4 { await Task.yield() }
        monitor.hintergrund()
        #expect(wartezeiten.werte == [30, 15, 15, 30])
    }

    @Test func backgroundStopsTheLoop() async {
        let monitor = monitor()
        wartezeiten.grenze = 1000
        abruf.standard = .success(.inaktiv)
        monitor.vordergrund()
        for _ in 0..<50 { await Task.yield() }
        monitor.hintergrund()
        let aufrufe = abruf.aufrufe
        for _ in 0..<50 { await Task.yield() }
        #expect(abruf.aufrufe == aufrufe)
    }

    // MARK: Selbstsperre

    @Test func locksOnlyAfterMoreThan120SecondsWithPassingProbe() async {
        let monitor = monitor()
        sonde.bestanden = true
        // Fehlschläge alle 15 s: bei 0 s beginnt der Zähler, bei genau 120 s ist es noch nicht „mehr als 120“.
        for _ in 0...8 {
            await monitor.abfragen()
            uhr.weiter(15)
        }
        #expect(monitor.failingSince != nil)
        #expect(!monitor.dienstNichtErreichbar)
        #expect(!monitor.sperrt)
        // Beim nächsten Durchgang sind 135 s vergangen.
        await monitor.abfragen()
        #expect(monitor.dienstNichtErreichbar)
        #expect(monitor.sperrt)
    }

    @Test func exactly120SecondsDoesNotLock() async {
        let monitor = monitor()
        await monitor.abfragen()
        uhr.weiter(120)
        await monitor.abfragen()
        #expect(!monitor.dienstNichtErreichbar)
        uhr.weiter(0.5)
        await monitor.abfragen()
        #expect(monitor.dienstNichtErreichbar)
    }

    @Test func failedProbeNeverLocksAndResetsCounter() async {
        let monitor = monitor()
        await monitor.abfragen()
        #expect(monitor.failingSince != nil)
        sonde.bestanden = false
        uhr.weiter(15)
        await monitor.abfragen()
        #expect(monitor.failingSince == nil)
        #expect(monitor.offline)
        uhr.weiter(500)
        await monitor.abfragen()
        #expect(!monitor.dienstNichtErreichbar)
    }

    @Test func noNetworkNeverLocksAndNeverProbes() async {
        let monitor = monitor()
        pfad.hatVerbindung = false
        for _ in 0..<20 {
            await monitor.abfragen()
            uhr.weiter(15)
        }
        #expect(sonde.aufrufe == 0)
        #expect(monitor.failingSince == nil)
        #expect(monitor.offline)
        #expect(!monitor.dienstNichtErreichbar)
        #expect(!monitor.sperrt)
    }

    @Test func probeRunsAtMostEvery15Seconds() async {
        let monitor = monitor()
        await monitor.abfragen()
        uhr.weiter(5)
        await monitor.abfragen()
        uhr.weiter(5)
        await monitor.abfragen()
        #expect(sonde.aufrufe == 1)
        uhr.weiter(5)
        await monitor.abfragen()
        #expect(sonde.aufrufe == 2)
    }

    @Test func foregroundResetsCounterAndNeverLocksOnOldTimestamp() async {
        let monitor = monitor()
        await monitor.abfragen()
        uhr.weiter(1000)
        #expect(monitor.failingSince != nil)
        monitor.vordergrund()
        #expect(monitor.failingSince == nil)
        monitor.hintergrund()
        #expect(!monitor.dienstNichtErreichbar)
    }

    @Test func foregroundQueriesFirstThenDecides() async {
        let monitor = monitor()
        wartezeiten.grenze = 1
        await monitor.abfragen()
        uhr.weiter(1000) // alter Zeitstempel allein sperrt nicht
        abruf.ergebnisse = [.success(.inaktiv)]
        monitor.vordergrund()
        for _ in 0..<100 where wartezeiten.werte.isEmpty { await Task.yield() }
        monitor.hintergrund()
        #expect(!monitor.dienstNichtErreichbar)
        #expect(monitor.failingSince == nil)
    }

    // MARK: Bestehende Sperren und letzte Meldung

    @Test func existingSelfLockSurvivesOfflineAndAirplaneMode() async {
        let monitor = monitor()
        await monitor.abfragen()
        uhr.weiter(121)
        await monitor.abfragen()
        #expect(monitor.dienstNichtErreichbar)

        pfad.hatVerbindung = false
        await monitor.abfragen()
        #expect(monitor.dienstNichtErreichbar)
        sonde.bestanden = false
        pfad.hatVerbindung = true
        await monitor.abfragen()
        #expect(monitor.dienstNichtErreichbar)
        #expect(monitor.sperrt)
    }

    @Test func validInactiveResponseUnlocks() async {
        let monitor = monitor()
        await monitor.abfragen()
        uhr.weiter(121)
        await monitor.abfragen()
        #expect(monitor.sperrt)
        abruf.ergebnisse = [.success(.inaktiv)]
        await monitor.abfragen()
        #expect(!monitor.sperrt)
        #expect(monitor.notice == nil)
        #expect(monitor.failingSince == nil)
    }

    @Test func blockStaysOnFailureAndOfflineUntilValidResponse() async {
        let monitor = monitor()
        abruf.ergebnisse = [.success(.aktiv(sperrMeldung))]
        await monitor.abfragen()
        #expect(monitor.sperrt)
        pfad.hatVerbindung = false
        await monitor.abfragen()
        #expect(monitor.sperrt)
        #expect(monitor.notice == sperrMeldung)
        abruf.ergebnisse = [.success(.inaktiv)]
        await monitor.abfragen()
        #expect(!monitor.sperrt)
    }

    @Test func lastNoticeStaysVisibleOnFailure() async {
        let monitor = monitor()
        abruf.ergebnisse = [.success(.aktiv(bannerMeldung))]
        await monitor.abfragen()
        await monitor.abfragen() // Fehlschlag
        #expect(monitor.banner == bannerMeldung)
    }

    @Test func blockedByNoticeBecomesBannerOnNewValidResponse() async {
        let monitor = monitor()
        abruf.ergebnisse = [.success(.aktiv(sperrMeldung)), .success(.aktiv(bannerMeldung))]
        await monitor.abfragen()
        #expect(monitor.sperrt)
        await monitor.abfragen()
        #expect(!monitor.sperrt)
        #expect(monitor.banner == bannerMeldung)
    }

    @Test func cancellationIsNotAFailure() async {
        let monitor = monitor()
        abruf.ergebnisse = [.failure(CancellationError())]
        await monitor.abfragen()
        #expect(monitor.failingSince == nil)
        #expect(sonde.aufrufe == 0)
    }
}

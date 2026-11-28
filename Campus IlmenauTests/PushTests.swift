import Foundation
import Testing
@testable import Campus_Ilmenau

// MARK: - Fakes

@MainActor
final class FakePushServer: PushServer {
    enum Aufruf: Equatable {
        case melde(PushGeraet)
        case meldeAb(String)
    }

    private(set) var aufrufe: [Aufruf] = []
    /// Ergebnisse der Reihe nach; ist die Liste leer, gelingt der Aufruf.
    var fehler: [PushServerFehler] = []

    var meldungen: [PushGeraet] { aufrufe.compactMap { if case .melde(let g) = $0 { g } else { nil } } }
    var abmeldungen: [String] { aufrufe.compactMap { if case .meldeAb(let t) = $0 { t } else { nil } } }

    func melde(_ geraet: PushGeraet) async throws {
        aufrufe.append(.melde(geraet))
        if !fehler.isEmpty { throw fehler.removeFirst() }
    }

    func meldeAb(token: String) async throws {
        aufrufe.append(.meldeAb(token))
        if !fehler.isEmpty { throw fehler.removeFirst() }
    }
}

@MainActor
final class FakeZentrum: BenachrichtigungsZentrum {
    var status: PushErlaubnis = .offen
    var nutzerStimmtZu = true
    private(set) var gefragt = 0
    private(set) var registriert = 0

    func erlaubnis() async -> PushErlaubnis { status }

    func erlaubnisAnfragen() async -> Bool {
        gefragt += 1
        status = nutzerStimmtZu ? .erlaubt : .verweigert
        return nutzerStimmtZu
    }

    func fuerPushRegistrieren() { registriert += 1 }
}

private let token32 = Data(repeating: 0xab, count: 32)
private let hex32 = String(repeating: "ab", count: 32)

@MainActor
private final class Umgebung {
    let server = FakePushServer()
    let defaults = UserDefaults(suiteName: "PushTests-\(UUID().uuidString)")!
    var sprache = AppLanguage.de
    var wartezeiten: [TimeInterval] = []
    var version = "1.4.2"

    func registrar(umgebung: PushUmgebung = .sandbox) -> PushRegistrar {
        PushRegistrar(
            server: server, speicher: PushSpeicher(defaults: defaults), sprache: { [unowned self] in sprache },
            appVersion: version, umgebung: umgebung, schlafen: { [unowned self] sekunden in await MainActor.run { wartezeiten.append(sekunden) } }
        )
    }
}

// MARK: - Token, Umgebung, Body, Link

struct PushModelleTests {
    @Test func hexTokenIsLowercaseHex() {
        #expect(PushToken.hex(Data([0x00, 0x0a, 0xff, 0x10])) == "000aff10")
        #expect(PushToken.hex(token32) == hex32)
        #expect(PushToken.hex(Data()).isEmpty)
    }

    @Test func knownBytesGiveTheExpectedHexString() {
        let daten = Data(0..<32)
        let hex = PushToken.hex(daten)
        #expect(hex == "000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f")
        #expect(hex.count == 64)
        #expect(PushToken.istGueltig(hex))
        // Wie die Formel aus der Aufgabe, damit beide Wege dasselbe ergeben.
        #expect(hex == daten.map { String(format: "%02x", $0) }.joined())
        // Längere Tokens (bis 100 Byte) bleiben gültig.
        #expect(PushToken.istGueltig(PushToken.hex(Data(repeating: 0xfe, count: 100))))
    }

    @Test func tokenValidityFollowsTheApiRules() {
        #expect(PushToken.istGueltig(hex32))
        #expect(PushToken.istGueltig(String(repeating: "a", count: 64)))
        #expect(PushToken.istGueltig(String(repeating: "0", count: 200)))
        #expect(!PushToken.istGueltig(String(repeating: "a", count: 63)))
        #expect(!PushToken.istGueltig(String(repeating: "a", count: 201)))
        #expect(!PushToken.istGueltig(String(repeating: "A", count: 64)))
        #expect(!PushToken.istGueltig(String(repeating: "g", count: 64)))
        #expect(!PushToken.istGueltig(String(repeating: "ä", count: 64)))
        #expect(!PushToken.istGueltig(""))
    }

    private func profil(_ umgebung: String?) -> Data {
        let rechte = umgebung.map { "<key>aps-environment</key><string>\($0)</string>" } ?? ""
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>Name</key><string>x</string>
        <key>Entitlements</key><dict>\(rechte)<key>get-task-allow</key><true/></dict></dict></plist>
        """
        // Wie ein signiertes Profil: Binärdaten davor und danach, das Plist im Klartext dazwischen.
        return Data([0x30, 0x82, 0x01, 0xff, 0x06, 0x09]) + Data(xml.utf8) + Data([0x00, 0x31, 0x82])
    }

    @Test func environmentComesFromTheProvisioningProfile() {
        #expect(PushUmgebung.bestimmen(profil: profil("development"), ohneProfil: .production) == .sandbox)
        #expect(PushUmgebung.bestimmen(profil: profil("production"), ohneProfil: .sandbox) == .production)
    }

    @Test func noProfileMeansStoreOrTestFlightUnlessDebug() {
        #expect(PushUmgebung.bestimmen(profil: nil, ohneProfil: .production) == .production)
        #expect(PushUmgebung.bestimmen(profil: nil, ohneProfil: .sandbox) == .sandbox)
        // Profil ohne lesbare Umgebung oder kaputt: die Vorgabe des Builds gilt.
        #expect(PushUmgebung.bestimmen(profil: profil(nil), ohneProfil: .sandbox) == .sandbox)
        #expect(PushUmgebung.bestimmen(profil: Data([1, 2, 3]), ohneProfil: .production) == .production)
    }

    @Test func bodyPerEnvironmentAndLanguage() throws {
        for (umgebung, sprache) in [(PushUmgebung.sandbox, AppLanguage.de), (.production, .en)] {
            let geraet = PushGeraet(token: hex32, lang: sprache, appVersion: "1.4.2", umgebung: umgebung)
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            let json = try #require(String(data: encoder.encode(geraet), encoding: .utf8))
            #expect(json == #"{"appVersion":"1.4.2","environment":"\#(umgebung.rawValue)","lang":"\#(sprache.rawValue)","platform":"ios","token":"\#(hex32)"}"#)
        }
    }

    @Test func linkIsOnlyReadWhenHTTPS() {
        #expect(PushLink.url(aus: ["link": "https://example.org/a"]) == URL(string: "https://example.org/a"))
        #expect(PushLink.url(aus: ["aps": ["alert": "x"], "link": "https://example.org"]) != nil)
        #expect(PushLink.url(aus: ["link": "http://example.org"]) == nil)
        #expect(PushLink.url(aus: ["link": "javascript:alert(1)"]) == nil)
        #expect(PushLink.url(aus: ["link": "campusilmenau://heute"]) == nil)
        #expect(PushLink.url(aus: ["link": "tel:112"]) == nil)
        #expect(PushLink.url(aus: ["link": 42]) == nil)
        #expect(PushLink.url(aus: ["link": ""]) == nil)
        #expect(PushLink.url(aus: [:]) == nil)
    }

    @MainActor
    @Test func tapOpensOnlyHTTPSLinks() {
        let eingang = PushEingang()
        eingang.angetippt(userInfo: ["link": "http://example.org"])
        #expect(eingang.ziel == nil)
        eingang.angetippt(userInfo: ["aps": ["alert": "x"]])
        #expect(eingang.ziel == nil)
        eingang.angetippt(userInfo: ["link": "https://example.org/neu"])
        #expect(eingang.ziel?.url == URL(string: "https://example.org/neu"))
    }
}

// MARK: - Server-Client

@MainActor
struct PushServerClientTests {
    private func client(_ verhalten: MeldungenStubProtocol.Verhalten) -> (PushServerClient, String) {
        let host = "p-\(UUID().uuidString.lowercased()).test"
        MeldungenStubProtocol.setze(verhalten, host: host)
        let konfiguration = URLSessionConfiguration.ephemeral
        konfiguration.protocolClasses = [MeldungenStubProtocol.self]
        return (PushServerClient(baseURL: "https://\(host)/develop", session: URLSession(configuration: konfiguration)), host)
    }

    @Test func putSendsTheDeviceAsJSON() async throws {
        let (client, host) = client(.antwort(status: 204, body: Data()))
        try await client.melde(PushGeraet(token: hex32, lang: .en, appVersion: "1.4.2", umgebung: .production))
        let anfrage = try #require(MeldungenStubProtocol.anfragen(host: host).first)
        #expect(anfrage.httpMethod == "PUT")
        #expect(anfrage.url?.path == "/develop/v1/push/devices")
        #expect(anfrage.value(forHTTPHeaderField: "Content-Type") == "application/json")
        let koerper = try #require(MeldungenStubProtocol.koerper(host: host).first)
        let json = try #require(JSONSerialization.jsonObject(with: koerper) as? [String: String])
        #expect(json == ["token": hex32, "platform": "ios", "lang": "en", "appVersion": "1.4.2", "environment": "production"])
    }

    @Test func deleteSendsOnlyTheToken() async throws {
        let (client, host) = client(.antwort(status: 204, body: Data()))
        try await client.meldeAb(token: hex32)
        let anfrage = try #require(MeldungenStubProtocol.anfragen(host: host).first)
        #expect(anfrage.httpMethod == "DELETE")
        #expect(anfrage.url?.path == "/develop/v1/push/devices")
        let koerper = try #require(MeldungenStubProtocol.koerper(host: host).first)
        #expect(try JSONSerialization.jsonObject(with: koerper) as? [String: String] == ["token": hex32])
    }

    @Test func statusCodesMapToErrors() async {
        let geraet = PushGeraet(token: hex32, lang: .de, appVersion: "1.0", umgebung: .sandbox)
        func fehler(_ verhalten: MeldungenStubProtocol.Verhalten) async -> PushServerFehler? {
            let (client, _) = client(verhalten)
            do { try await client.melde(geraet); return nil } catch let f as PushServerFehler { return f } catch { return nil }
        }
        #expect(await fehler(.antwort(status: 400, body: Data())) == .abgelehnt(status: 400))
        #expect(await fehler(.antwort(status: 413, body: Data())) == .abgelehnt(status: 413))
        #expect(await fehler(.antwort(status: 429, body: Data(), headers: ["Retry-After": "42"])) == .rateLimit(retryAfter: 42))
        #expect(await fehler(.antwort(status: 429, body: Data())) == .rateLimit(retryAfter: nil))
        #expect(await fehler(.antwort(status: 503, body: Data())) == .status(503))
        #expect(await fehler(.antwort(status: 200, body: Data())) == .status(200))
        #expect(await fehler(.verbindungsfehler) == .netz)
    }
}

// MARK: - Melde-Logik

@MainActor
struct PushRegistrarTests {
    private let umgebung = Umgebung()

    @Test func tokenIsIgnoredWhileInactive() async {
        let registrar = umgebung.registrar()
        registrar.tokenErhalten(token32)
        await registrar.warteAufAbschluss()
        #expect(umgebung.server.aufrufe.isEmpty)
    }

    @Test func firstTokenIsReportedWithAllFields() async {
        let registrar = umgebung.registrar(umgebung: .production)
        registrar.aktivieren()
        registrar.tokenErhalten(token32)
        await registrar.warteAufAbschluss()
        #expect(umgebung.server.meldungen == [PushGeraet(token: hex32, lang: .de, appVersion: "1.4.2", umgebung: .production)])
        #expect(PushSpeicher(defaults: umgebung.defaults).token == hex32)
    }

    @Test func invalidTokenIsNotReported() async {
        let registrar = umgebung.registrar()
        registrar.aktivieren()
        registrar.tokenErhalten(Data(repeating: 1, count: 8))
        await registrar.warteAufAbschluss()
        #expect(umgebung.server.aufrufe.isEmpty)
    }

    @Test func sameStateIsNotReportedTwiceInOneRun() async {
        let registrar = umgebung.registrar()
        registrar.aktivieren()
        registrar.tokenErhalten(token32)
        await registrar.warteAufAbschluss()
        // Foreground-Wechsel, erneutes didRegister, Prüfung ohne Änderung: alles ohne neue Meldung.
        registrar.tokenErhalten(token32)
        registrar.neuPruefen()
        registrar.neuPruefen()
        await registrar.warteAufAbschluss()
        #expect(umgebung.server.meldungen.count == 1)
    }

    @Test func everyStartReportsAgain() async {
        for _ in 0..<3 {
            let neuerStart = umgebung.registrar()
            neuerStart.aktivieren()
            neuerStart.tokenErhalten(token32)
            await neuerStart.warteAufAbschluss()
        }
        #expect(umgebung.server.meldungen.count == 3)
    }

    @Test func changedLanguageVersionOrTokenReportsAgain() async {
        let registrar = umgebung.registrar()
        registrar.aktivieren()
        registrar.tokenErhalten(token32)
        await registrar.warteAufAbschluss()

        umgebung.sprache = .en
        registrar.neuPruefen()
        await registrar.warteAufAbschluss()
        #expect(umgebung.server.meldungen.last?.lang == "en")

        registrar.tokenErhalten(Data(repeating: 0xcd, count: 32))
        await registrar.warteAufAbschluss()
        #expect(umgebung.server.meldungen.last?.token == String(repeating: "cd", count: 32))
        #expect(umgebung.server.meldungen.count == 3)

        // Neue App-Version: kommt nur mit einem neuen Start (neuer Registrar mit neuer Version).
        umgebung.version = "1.5.0"
        let neuerStart = umgebung.registrar()
        neuerStart.aktivieren()
        neuerStart.tokenErhalten(token32)
        await neuerStart.warteAufAbschluss()
        #expect(umgebung.server.meldungen.last?.appVersion == "1.5.0")
    }

    // MARK: Wiederholen

    @Test func failuresAreRetriedWithGrowingBackoffUntilItWorks() async {
        umgebung.server.fehler = [.status(503), .netz, .status(500)]
        let registrar = umgebung.registrar()
        registrar.aktivieren()
        registrar.tokenErhalten(token32)
        await registrar.warteAufAbschluss()
        #expect(umgebung.server.meldungen.count == 4)
        #expect(umgebung.wartezeiten == [5, 15, 60])
        #expect(registrar.gemeldet != nil)
    }

    @Test func retryAfterOf429IsRespected() async {
        umgebung.server.fehler = [.rateLimit(retryAfter: 42), .rateLimit(retryAfter: nil)]
        let registrar = umgebung.registrar()
        registrar.aktivieren()
        registrar.tokenErhalten(token32)
        await registrar.warteAufAbschluss()
        #expect(umgebung.wartezeiten == [42, 60])
        #expect(umgebung.server.meldungen.count == 3)
    }

    @Test func rejectedRequestIsNotRetriedButTheNextTriggerTriesAgain() async {
        umgebung.server.fehler = [.abgelehnt(status: 400)]
        let registrar = umgebung.registrar()
        registrar.aktivieren()
        registrar.tokenErhalten(token32)
        await registrar.warteAufAbschluss()
        #expect(umgebung.server.meldungen.count == 1)
        #expect(umgebung.wartezeiten.isEmpty)
        #expect(registrar.gemeldet == nil)
        registrar.neuPruefen()
        await registrar.warteAufAbschluss()
        #expect(umgebung.server.meldungen.count == 2)
        #expect(registrar.gemeldet != nil)
    }

    @Test func givesUpAfterTheMaximumNumberOfAttempts() async {
        umgebung.server.fehler = Array(repeating: .status(500), count: 20)
        let registrar = umgebung.registrar()
        registrar.aktivieren()
        registrar.tokenErhalten(token32)
        await registrar.warteAufAbschluss()
        #expect(umgebung.server.meldungen.count == PushRegistrar.maxVersuche)
        #expect(umgebung.wartezeiten == [5, 15, 60, 300, 900])
        #expect(registrar.gemeldet == nil)
    }

    // MARK: Abmelden

    @Test func deregisteringSendsDeleteAndStopsReporting() async {
        let registrar = umgebung.registrar()
        registrar.aktivieren()
        registrar.tokenErhalten(token32)
        await registrar.warteAufAbschluss()

        registrar.abmelden()
        await registrar.warteAufAbschluss()
        #expect(umgebung.server.abmeldungen == [hex32])
        #expect(PushSpeicher(defaults: umgebung.defaults).token == nil)
        #expect(PushSpeicher(defaults: umgebung.defaults).ausstehendeAbmeldung == nil)

        // Ein spätes Token oder eine Prüfung meldet nichts mehr an.
        registrar.tokenErhalten(token32)
        registrar.neuPruefen()
        await registrar.warteAufAbschluss()
        #expect(umgebung.server.meldungen.count == 1)
    }

    @Test func deregisteringWithoutKnownTokenSendsNothing() async {
        let registrar = umgebung.registrar()
        registrar.abmelden()
        await registrar.warteAufAbschluss()
        #expect(umgebung.server.aufrufe.isEmpty)
    }

    @Test func failedDeleteIsRetriedAndStaysPendingAcrossStarts() async {
        let registrar = umgebung.registrar()
        registrar.aktivieren()
        registrar.tokenErhalten(token32)
        await registrar.warteAufAbschluss()

        umgebung.server.fehler = Array(repeating: .netz, count: PushRegistrar.maxVersuche)
        registrar.abmelden()
        await registrar.warteAufAbschluss()
        #expect(umgebung.server.abmeldungen.count == PushRegistrar.maxVersuche)
        #expect(PushSpeicher(defaults: umgebung.defaults).ausstehendeAbmeldung == hex32)

        // Nächster Start: die offene Abmeldung wird wiederholt und geht durch.
        let neuerStart = umgebung.registrar()
        neuerStart.offeneAbmeldungWiederholen()
        await neuerStart.warteAufAbschluss()
        #expect(umgebung.server.abmeldungen.last == hex32)
        #expect(PushSpeicher(defaults: umgebung.defaults).ausstehendeAbmeldung == nil)
    }
}

// MARK: - Schalter und Berechtigung

@MainActor
struct PushEinstellungTests {
    private let umgebung = Umgebung()
    private let zentrum = FakeZentrum()

    private func einstellung() -> (PushEinstellung, PushRegistrar) {
        let registrar = umgebung.registrar()
        return (PushEinstellung(zentrum: zentrum, registrar: registrar, speicher: PushSpeicher(defaults: umgebung.defaults)), registrar)
    }

    @Test func permissionIsOnlyAskedWhenTheUserSwitchesOn() async {
        let (einstellung, registrar) = einstellung()
        await einstellung.beimStart()
        await einstellung.imVordergrund()
        #expect(zentrum.gefragt == 0)

        await einstellung.einschalten()
        #expect(zentrum.gefragt == 1)
        #expect(einstellung.istAn)
        #expect(zentrum.registriert == 1)
        #expect(registrar.aktiv)
    }

    @Test func denyingThePermissionKeepsTheSwitchOff() async {
        zentrum.nutzerStimmtZu = false
        let (einstellung, registrar) = einstellung()
        await einstellung.einschalten()
        #expect(!einstellung.istAn)
        #expect(einstellung.systemVerweigert)
        #expect(zentrum.registriert == 0)
        #expect(!registrar.aktiv)
    }

    @Test func alreadyDeniedDoesNotAskAgain() async {
        zentrum.status = .verweigert
        let (einstellung, _) = einstellung()
        await einstellung.einschalten()
        #expect(zentrum.gefragt == 0)
        #expect(einstellung.systemVerweigert)
        #expect(!einstellung.istAn)
    }

    @Test func switchingOffDeregistersTheDevice() async {
        let (einstellung, registrar) = einstellung()
        await einstellung.einschalten()
        registrar.tokenErhalten(token32)
        await registrar.warteAufAbschluss()

        await einstellung.ausschalten()
        await registrar.warteAufAbschluss()
        #expect(!einstellung.istAn)
        #expect(umgebung.server.abmeldungen == [hex32])
        #expect(PushSpeicher(defaults: umgebung.defaults).istAktiv == false)
    }

    @Test func startRegistersAgainWhenOnAndAllowed() async {
        zentrum.status = .erlaubt
        PushSpeicher(defaults: umgebung.defaults).istAktiv = true
        let (einstellung, registrar) = einstellung()
        await einstellung.beimStart()
        #expect(zentrum.registriert == 1)
        #expect(registrar.aktiv)
    }

    @Test func startWithRevokedPermissionDeregistersAndSwitchesOff() async {
        zentrum.status = .erlaubt
        PushSpeicher(defaults: umgebung.defaults).istAktiv = true
        PushSpeicher(defaults: umgebung.defaults).token = hex32
        zentrum.status = .verweigert
        let (einstellung, registrar) = einstellung()
        await einstellung.beimStart()
        await registrar.warteAufAbschluss()
        #expect(!einstellung.istAn)
        #expect(zentrum.registriert == 0)
        #expect(umgebung.server.abmeldungen == [hex32])
    }

    @Test func foregroundOnlyChecksAndNeverReports() async {
        zentrum.status = .erlaubt
        PushSpeicher(defaults: umgebung.defaults).istAktiv = true
        let (einstellung, registrar) = einstellung()
        await einstellung.imVordergrund()
        await einstellung.imVordergrund()
        await registrar.warteAufAbschluss()
        #expect(zentrum.registriert == 0)
        #expect(umgebung.server.aufrufe.isEmpty)

        zentrum.status = .verweigert
        await einstellung.imVordergrund()
        #expect(!einstellung.istAn)
        #expect(einstellung.systemVerweigert)
    }
}

#if DEBUG
@MainActor
struct PushDebugTests {
    @Test func reasonIsEmptyWithToken() {
        #expect(PushDebugInfo.grund(token: hex32, fehler: nil, erlaubnis: .erlaubt, schalterAn: true) == nil)
    }

    @Test func reasonNamesWhyThereIsNoToken() {
        #expect(PushDebugInfo.grund(token: nil, fehler: "no valid aps-environment", erlaubnis: .erlaubt, schalterAn: true)?.contains("no valid aps-environment") == true)
        #expect(PushDebugInfo.grund(token: nil, fehler: nil, erlaubnis: .verweigert, schalterAn: false)?.contains("verweigert") == true)
        #expect(PushDebugInfo.grund(token: nil, fehler: nil, erlaubnis: .offen, schalterAn: false)?.contains("ausgeschaltet") == true)
        #expect(PushDebugInfo.grund(token: nil, fehler: nil, erlaubnis: .erlaubt, schalterAn: true)?.contains("Noch nicht registriert") == true)
    }

    @Test func infoKeepsTokenOrError() {
        let info = PushDebugInfo()
        info.registrierungFehlgeschlagen("Fehler")
        #expect(info.token == nil && info.fehler == "Fehler")
        info.tokenErhalten(hex32)
        #expect(info.token == hex32 && info.fehler == nil)
    }
}
#endif

// MARK: - Banner im Vordergrund

struct InAppPushTests {
    @Test func readsTitleBodyAndHTTPSLinkFromTheAlertDictionary() throws {
        let push = try #require(InAppPush(userInfo: [
            "aps": ["alert": ["title": " Mensa zu ", "body": "Bis Freitag."], "sound": "default"],
            "link": "https://example.org/mensa"
        ]))
        #expect(push.title == "Mensa zu")
        #expect(push.body == "Bis Freitag.")
        #expect(push.link == URL(string: "https://example.org/mensa"))
        #expect(push.vorlesetext == "Mensa zu. Bis Freitag.")
    }

    @Test func plainStringAlertIsTheBody() throws {
        let push = try #require(InAppPush(userInfo: ["aps": ["alert": "Nur Text"]]))
        #expect(push.title == nil)
        #expect(push.body == "Nur Text")
        #expect(push.link == nil)
    }

    @Test func nonHTTPSLinkIsDroppedButTheMessageStays() throws {
        let push = try #require(InAppPush(userInfo: ["aps": ["alert": "Text"], "link": "http://example.org"]))
        #expect(push.link == nil)
    }

    @Test func messagesWithoutReadableTextAreNotShownAsBanner() {
        #expect(InAppPush(userInfo: [:]) == nil)
        #expect(InAppPush(userInfo: ["aps": ["sound": "default"]]) == nil)
        #expect(InAppPush(userInfo: ["aps": ["alert": ["title": "  ", "body": ""]]]) == nil)
    }
}

@MainActor
struct PushEingangBannerTests {
    private func push(_ text: String, link: String? = nil) -> InAppPush {
        var info: [AnyHashable: Any] = ["aps": ["alert": text]]
        if let link { info["link"] = link }
        return InAppPush(userInfo: info)!
    }

    /// Ein Eingang, dessen Wartezeit nie endet (außer die Aufgabe wird abgebrochen).
    private func haengend() -> PushEingang {
        PushEingang(schlafen: { _ in try await Task.sleep(for: .seconds(100_000)) })
    }

    @Test func bannerIsShownAndReplacedByTheNewerMessage() {
        let eingang = haengend()
        eingang.zeige(push("eins"))
        #expect(eingang.banner?.body == "eins")
        eingang.zeige(push("zwei"))
        #expect(eingang.banner?.body == "zwei")
    }

    @Test func bannerDisappearsAfterFiveSeconds() async {
        var gewartet: [TimeInterval] = []
        let eingang = PushEingang(schlafen: { sekunden in await MainActor.run { gewartet.append(sekunden) } })
        eingang.zeige(push("kurz"))
        for _ in 0..<100 where eingang.banner != nil { await Task.yield() }
        #expect(eingang.banner == nil)
        #expect(gewartet == [5])
    }

    @Test func theTimerOfAnOlderMessageDoesNotRemoveANewerOne() async {
        let eingang = haengend()
        let alt = push("alt")
        eingang.zeige(alt)
        eingang.zeige(push("neu"))
        for _ in 0..<50 { await Task.yield() }
        #expect(eingang.banner?.body == "neu")
    }

    @Test func closingRemovesTheBannerWithoutOpeningAnything() {
        let eingang = haengend()
        eingang.zeige(push("x", link: "https://example.org"))
        eingang.schliesseBanner()
        #expect(eingang.banner == nil)
        #expect(eingang.ziel == nil)
    }

    @Test func tappingOpensTheHTTPSLinkAndClosesTheBanner() {
        let eingang = haengend()
        eingang.zeige(push("x", link: "https://example.org/a"))
        eingang.bannerAngetippt()
        #expect(eingang.banner == nil)
        #expect(eingang.ziel?.url == URL(string: "https://example.org/a"))
    }

    @Test func tappingWithoutLinkOnlyClosesTheBanner() {
        let eingang = haengend()
        eingang.zeige(push("ohne Link"))
        eingang.bannerAngetippt()
        #expect(eingang.banner == nil)
        #expect(eingang.ziel == nil)
    }

    @Test func tappingWithNoBannerDoesNothing() {
        let eingang = haengend()
        eingang.bannerAngetippt()
        #expect(eingang.ziel == nil)
    }
}

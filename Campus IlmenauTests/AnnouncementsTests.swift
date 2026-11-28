import Foundation
import Testing
@testable import Campus_Ilmenau

@MainActor
final class FakeMitteilungenAbruf: AnnouncementsAbruf {
    struct Ausfall: Error {}
    var ergebnisse: [Result<[Announcement], Error>] = []
    private(set) var aufrufe = 0

    func abrufen() async throws -> [Announcement] {
        aufrufe += 1
        let ergebnis = ergebnisse.isEmpty ? .failure(Ausfall()) : ergebnisse.removeFirst()
        return try ergebnis.get()
    }
}

@MainActor
struct AnnouncementsServiceTests {
    private func service(status: Int = 200, json: String) -> (AnnouncementsService, String) {
        let host = "a-\(UUID().uuidString.lowercased()).test"
        MeldungenStubProtocol.setze(.antwort(status: status, body: Data(json.utf8)), host: host)
        let konfiguration = URLSessionConfiguration.ephemeral
        konfiguration.protocolClasses = [MeldungenStubProtocol.self]
        return (AnnouncementsService(
            baseURL: "https://\(host)/develop", session: URLSession(configuration: konfiguration),
            appVersion: "1.4.2", sprache: { .de }
        ), host)
    }

    @Test func decodesListInServerOrder() async throws {
        let (service, host) = service(json: """
        {"object":"list","data":[
          {"object":"announcement","id":"ann_2","severity":"warning","title":"Warnung","body":"Text","linkUrl":"https://example.org/a","linkLabel":"Mehr",
           "revision":3,"startsAt":"2026-11-25T10:00:00.000Z","endsAt":null,"extra":1},
          {"object":"announcement","id":"ann_1","severity":"info","title":"Info","body":"Text","linkUrl":null,"linkLabel":null,
           "revision":1,"startsAt":"2026-11-20T08:00:00.000Z","endsAt":"2026-12-01T00:00:00.000Z"}]}
        """)
        let liste = try await service.abrufen()
        #expect(liste.map(\.id) == ["ann_2", "ann_1"])
        #expect(liste[0].severity == .warning)
        #expect(liste[0].revision == 3)
        #expect(liste[0].linkURL == URL(string: "https://example.org/a"))
        #expect(liste[0].linkLabel == "Mehr")
        #expect(liste[0].startsAt != nil)
        #expect(liste[0].endsAt == nil)
        #expect(liste[1].linkURL == nil)
        #expect(liste[1].endsAt != nil)
        let anfrage = try #require(MeldungenStubProtocol.anfragen(host: host).first)
        #expect(anfrage.url?.path == "/develop/v1/announcements")
        #expect(anfrage.url?.query == "platform=ios&appVersion=1.4.2&lang=de")
    }

    /// Die Antwort der Dev-API für die Konsolen-Mitteilung „Test“, unverändert (28.11.2026).
    @Test func realDevResponseWithMillisecondsAndNullFieldsIsDecoded() async throws {
        let (service, _) = service(json: """
        {"object":"list","data":[{"object":"announcement","id":"ann_265a77d0-c93d-4003-bcac-790bd013f4fa","severity":"info","title":"Test","body":"Meine Nachricht","linkUrl":null,"linkLabel":null,"revision":1,"startsAt":"2026-11-28T11:00:00.000Z","endsAt":null}]}
        """)
        let eintrag = try #require(try await service.abrufen().first)
        #expect(eintrag.title == "Test")
        #expect(eintrag.body == "Meine Nachricht")
        #expect(eintrag.revision == 1)
        #expect(eintrag.startsAt == Date(timeIntervalSince1970: 1_795_863_600))
        #expect(eintrag.endsAt == nil)
        #expect(eintrag.linkURL == nil)
    }

    @Test func emptyListIsValid() async throws {
        let (service, _) = service(json: #"{"object":"list","data":[]}"#)
        #expect(try await service.abrufen().isEmpty)
    }

    @Test func unknownSeverityIsShownAsInfoAndNonHTTPSLinkIsDropped() async throws {
        let (service, _) = service(json: """
        {"object":"list","data":[{"id":"ann_1","severity":"critical","title":"T","body":"B","linkUrl":"http://example.org","linkLabel":"Los","revision":1}]}
        """)
        let eintrag = try #require(try await service.abrufen().first)
        #expect(eintrag.severity == .info)
        #expect(eintrag.linkURL == nil)
        #expect(eintrag.linkLabel == nil)
    }

    @Test func failuresThrow() async {
        for (status, json) in [(500, #"{"error":{"code":"x"}}"#), (400, #"{"error":{"code":"x"}}"#), (200, "kaputt"),
                               (200, #"{"object":"list"}"#), (200, #"{"object":"event","data":[]}"#),
                               (200, #"{"object":"list","data":[{"id":"ann_1","title":"T","body":"B"}]}"#)] {
            let (service, _) = service(status: status, json: json)
            await #expect(throws: (any Error).self, "\(status) \(json)") { _ = try await service.abrufen() }
        }
    }
}

@MainActor
struct AnnouncementsStoreTests {
    let abruf = FakeMitteilungenAbruf()
    let uhr = FakeUhr()
    let defaults = UserDefaults(suiteName: "AnnouncementsTests-\(UUID().uuidString)")!
    var sprache = Sprache()

    @MainActor final class Sprache { var wert = AppLanguage.de }

    private func store() -> AnnouncementsStore {
        let sprache = sprache
        return AnnouncementsStore(abruf: abruf, defaults: defaults, jetzt: { [uhr] in uhr.jetzt }, sprache: { sprache.wert })
    }

    private func eintrag(_ id: String, revision: Int = 1, severity: Announcement.Severity = .info) -> Announcement {
        Announcement(id: id, severity: severity, title: "Titel \(id)", body: "Text", revision: revision)
    }

    // MARK: Filter „weggeklickt“

    @Test func dismissedWithSameRevisionStaysHidden() async {
        let store = store()
        abruf.ergebnisse = [.success([eintrag("a"), eintrag("b")]), .success([eintrag("a"), eintrag("b")])]
        await store.aktualisieren()
        store.wegklicken(eintrag("a"))
        #expect(store.sichtbar.map(\.id) == ["b"])
        uhr.weiter(61)
        await store.aktualisieren()
        #expect(store.sichtbar.map(\.id) == ["b"])
    }

    @Test func newRevisionShowsAgain() async {
        let store = store()
        abruf.ergebnisse = [.success([eintrag("a", revision: 1)]), .success([eintrag("a", revision: 2)])]
        await store.aktualisieren()
        store.wegklicken(eintrag("a", revision: 1))
        #expect(store.sichtbar.isEmpty)
        uhr.weiter(61)
        await store.aktualisieren()
        #expect(store.sichtbar.map(\.id) == ["a"])
        store.wegklicken(eintrag("a", revision: 2))
        #expect(store.sichtbar.isEmpty)
    }

    @Test func dismissalSurvivesRestart() async {
        let erster = store()
        abruf.ergebnisse = [.success([eintrag("a")]), .success([eintrag("a")])]
        await erster.aktualisieren()
        erster.wegklicken(eintrag("a"))
        let zweiter = store()
        await zweiter.aktualisieren()
        #expect(zweiter.sichtbar.isEmpty)
    }

    // MARK: Aufräumen

    @Test func successfulResponseDropsDismissedIDsThatAreGone() async {
        let store = store()
        abruf.ergebnisse = [.success([eintrag("a"), eintrag("b")]), .success([eintrag("b")])]
        await store.aktualisieren()
        store.wegklicken(eintrag("a"))
        store.wegklicken(eintrag("b"))
        #expect(store.weggeklickt.keys.sorted() == ["a", "b"])
        uhr.weiter(61)
        await store.aktualisieren()
        #expect(store.weggeklickt == ["b": 1])
        #expect((defaults.dictionary(forKey: AnnouncementsStore.schluessel) as? [String: Int]) == ["b": 1])
    }

    @Test func emptyListCleansEverything() async {
        let store = store()
        abruf.ergebnisse = [.success([eintrag("a")]), .success([])]
        await store.aktualisieren()
        store.wegklicken(eintrag("a"))
        uhr.weiter(61)
        await store.aktualisieren()
        #expect(store.geladene.isEmpty)
        #expect(store.weggeklickt.isEmpty)
    }

    // MARK: Fehlschlag

    @Test func failureKeepsLastKnownListAndDismissals() async {
        let store = store()
        abruf.ergebnisse = [.success([eintrag("a"), eintrag("b")]), .failure(FakeMitteilungenAbruf.Ausfall())]
        await store.aktualisieren()
        store.wegklicken(eintrag("a"))
        uhr.weiter(61)
        await store.aktualisieren()
        #expect(abruf.aufrufe == 2)
        #expect(store.geladene.map(\.id) == ["a", "b"])
        #expect(store.sichtbar.map(\.id) == ["b"])
        #expect(store.weggeklickt == ["a": 1])
    }

    @Test func failureOnFirstLoadShowsNothing() async {
        let store = store()
        await store.aktualisieren()
        #expect(store.sichtbar.isEmpty)
    }

    // MARK: Takt, Reihenfolge, Grenze

    @Test func loadsAtMostEvery60Seconds() async {
        let store = store()
        abruf.ergebnisse = [.success([eintrag("a")]), .success([eintrag("a")])]
        await store.aktualisieren()
        uhr.weiter(59)
        await store.aktualisieren()
        #expect(abruf.aufrufe == 1)
        uhr.weiter(1)
        await store.aktualisieren()
        #expect(abruf.aufrufe == 2)
    }

    @Test func failedAttemptAlsoWaits60Seconds() async {
        let store = store()
        await store.aktualisieren()
        uhr.weiter(30)
        await store.aktualisieren()
        #expect(abruf.aufrufe == 1)
    }

    @Test func newLanguageLoadsImmediately() async {
        let store = store()
        abruf.ergebnisse = [.success([eintrag("a")]), .success([eintrag("a")])]
        await store.aktualisieren()
        sprache.wert = .en
        await store.aktualisieren()
        #expect(abruf.aufrufe == 2)
    }

    @Test func keepsServerOrderAndCapsAt20() async {
        let store = store()
        let viele = (0..<25).map { eintrag("ann_\($0)", severity: $0 == 24 ? .warning : .info) }
        abruf.ergebnisse = [.success(viele)]
        await store.aktualisieren()
        #expect(store.geladene.count == 20)
        #expect(store.sichtbar.map(\.id) == (0..<20).map { "ann_\($0)" })
    }

    // MARK: Takt im Vordergrund

    @MainActor final class Takt {
        var wartezeiten: [TimeInterval] = []
        var grenze = 3
    }

    private func store(takt: Takt) -> AnnouncementsStore {
        let sprache = sprache
        return AnnouncementsStore(
            abruf: abruf, defaults: defaults, jetzt: { [uhr] in uhr.jetzt }, sprache: { sprache.wert },
            schlafen: { [uhr] sekunden in
                // Kein echtes Warten: die Uhr springt vor, nach `grenze` Runden endet die Schleife.
                await MainActor.run {
                    takt.wartezeiten.append(sekunden)
                    uhr.weiter(sekunden)
                }
                if await MainActor.run(body: { takt.wartezeiten.count >= takt.grenze }) { throw CancellationError() }
                await Task.yield()
            }
        )
    }

    @Test func newlyPublishedNoticeAppearsWhileTheAppStaysInTheForeground() async {
        let takt = Takt()
        let store = store(takt: takt)
        // Erste Abfrage: noch nichts freigegeben. Eine Minute später ist die Mitteilung da.
        abruf.ergebnisse = [.success([]), .success([eintrag("neu")])]
        store.vordergrund()
        for _ in 0..<200 where store.sichtbar.isEmpty { await Task.yield() }
        store.hintergrund()
        #expect(store.sichtbar.map(\.id) == ["neu"])
        #expect(takt.wartezeiten.first == 60)
    }

    @Test func foregroundLoopPollsEvery60SecondsNeverFaster() async {
        let takt = Takt()
        takt.grenze = 3
        let store = store(takt: takt)
        abruf.ergebnisse = [.success([]), .success([]), .success([]), .success([])]
        store.vordergrund()
        for _ in 0..<200 where takt.wartezeiten.count < 3 { await Task.yield() }
        store.hintergrund()
        #expect(takt.wartezeiten == [60, 60, 60])
        #expect(abruf.aufrufe == 3)
    }

    @Test func backgroundStopsThePolling() async {
        let takt = Takt()
        takt.grenze = 1000
        let store = store(takt: takt)
        abruf.ergebnisse = Array(repeating: .success([]), count: 1000)
        store.vordergrund()
        for _ in 0..<30 { await Task.yield() }
        store.hintergrund()
        let aufrufe = abruf.aufrufe
        for _ in 0..<30 { await Task.yield() }
        #expect(abruf.aufrufe == aufrufe)
        #expect(aufrufe >= 1)
    }

    @Test func dismissedNoticeStaysGoneAcrossPolls() async {
        let takt = Takt()
        takt.grenze = 3
        let store = store(takt: takt)
        abruf.ergebnisse = Array(repeating: .success([eintrag("a")]), count: 5)
        store.vordergrund()
        for _ in 0..<200 where store.geladene.isEmpty { await Task.yield() }
        store.wegklicken(eintrag("a"))
        for _ in 0..<200 where takt.wartezeiten.count < 3 { await Task.yield() }
        store.hintergrund()
        #expect(store.sichtbar.isEmpty)
        #expect(abruf.aufrufe >= 2)
    }
}

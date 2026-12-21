import Foundation
import Testing
@testable import Campus_Ilmenau

struct MensaDetailTests {
    private func meal(
        name: String = "Linsen-Dal",
        badges: [String] = [],
        categories: [String] = [],
        allergies: [String] = [],
        additives: [String] = [],
        components: [MensaMealComponent] = [],
        price: MensaMealPrice = MensaMealPrice(student: 2.9, staff: 4.4, guest: nil, currency: "€")
    ) -> MensaMeal {
        MensaMeal(
            id: "x", category: "Mittagessen", name: name, description: nil, price: price,
            allergies: allergies, badges: badges, additives: additives, categories: categories,
            co2GramPerPortion: nil, components: components, canteenName: "Mensa Ehrenberg", date: .now,
            allergenCodes: allergies.map { MensaCodeRef(code: MensaAllergen.migratedCode($0), name: $0) }
        )
    }

    // MARK: - Preise

    @Test func pricesUseGermanFormatAndDashForMissing() {
        let price = MensaMealPrice(student: 2.9, staff: 4.4, guest: nil, currency: "€")
        #expect(price.formatted(for: .studierende).replacingOccurrences(of: "\u{00A0}", with: " ") == "2,90 €")
        #expect(price.formatted(for: .bedienstete).replacingOccurrences(of: "\u{00A0}", with: " ") == "4,40 €")
        #expect(price.formatted(for: .gaeste) == "–")
    }

    // MARK: - Chips

    @Test func veganMealShowsOnlyVeganInList() {
        let chips = meal(badges: ["Vegan", "Vegetarisch"]).listChips
        #expect(chips.map(\.title) == ["Vegan"])
    }

    @Test func detailAddsOtherCategoriesAsNeutralChips() {
        let chips = meal(badges: ["Vegan"], categories: ["Regional", "Kinderessen", "Vegan", "Kinderessen"]).detailChips
        #expect(chips.map(\.title) == ["Vegan", "Regional", "Kinderessen"])
        #expect(chips.last?.variant == .neutral)
    }

    @Test func duplicateAllergensAndAdditivesAreShownOnce() {
        let m = meal(allergies: ["Sellerie", "Sellerie", "Weizen"], additives: ["Farbstoff", "Farbstoff"])
        #expect(m.uniqueAllergies == ["Sellerie", "Weizen"])
        #expect(m.uniqueAdditives == ["Farbstoff"])
    }

    // MARK: - Bestandteile

    @Test func componentCodesAreSplitIntoAllergensAndAdditives() {
        let m = meal(
            allergies: ["Sellerie"],
            additives: ["Antioxidationsmittel"],
            components: [
                MensaMealComponent(name: "Mango-Chutney", codes: [], codeRefs: [
                    MensaCodeRef(code: "Sen", name: "Senf"), MensaCodeRef(code: "3", name: "Antioxidationsmittel"),
                    MensaCodeRef(code: "V*", name: "Vegan"), MensaCodeRef(code: "K", name: "Knoblauch")
                ]),
                MensaMealComponent(name: "Basmatireis", codes: [], codeRefs: [
                    MensaCodeRef(code: "odZ", name: "Ohne Zusatzstoffe"), MensaCodeRef(code: "V*", name: "Vegan")
                ])
            ]
        )
        let infos = m.componentInfos
        #expect(infos[0].allergens == ["Senf"])
        #expect(infos[0].additives == ["Antioxidationsmittel"])
        #expect(infos[0].infoText == "Allergene: Senf · Zusatzstoffe: Antioxidationsmittel")
        // Symbole und „Ohne Zusatzstoffe“ zählen nicht.
        #expect(infos[1].infoText == "Keine weiteren Angaben")
    }

    // MARK: - Öffnungszeiten

    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }()

    private func date(day: Int, hour: Int, minute: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute))!
    }

    private var ehrenbergHours: [OpeningHour] {
        ["mon", "tue", "wed", "thu"].map { OpeningHour(weekday: $0, opensAt: "11:00", closesAt: "14:00") }
            + [OpeningHour(weekday: "fri", opensAt: "11:00", closesAt: "13:30")]
    }

    private var cafeteriaHours: [OpeningHour] {
        ["mon", "tue", "wed", "thu"].map { OpeningHour(weekday: $0, opensAt: "08:00", closesAt: "20:00") }
            + [OpeningHour(weekday: "fri", opensAt: "08:00", closesAt: "19:30"),
               OpeningHour(weekday: "sat", opensAt: "11:30", closesAt: "14:00")]
    }

    @Test func weekRowsMergeDaysWithEqualHours() {
        let rows = MensaOpeningHours.weekRows(for: ehrenbergHours)
        #expect(rows.map(\.label) == ["Montag – Donnerstag", "Freitag", "Samstag, Sonntag"])
        #expect(rows.map(\.value) == ["11:00–14:00", "11:00–13:30", "geschlossen"])
    }

    @Test func weekRowsKeepSaturdayWhenOpen() {
        let rows = MensaOpeningHours.weekRows(for: cafeteriaHours)
        #expect(rows.map(\.label) == ["Montag – Donnerstag", "Freitag", "Samstag", "Sonntag"])
    }

    @Test func todayTextFollowsTheWeekday() {
        // 4. November 2026 ist ein Mittwoch, der 6. ein Freitag, der 8. ein Sonntag.
        #expect(MensaOpeningHours.todayText(for: ehrenbergHours, now: date(day: 4, hour: 9, minute: 0), calendar: calendar) == "11:00–14:00 Uhr")
        #expect(MensaOpeningHours.todayText(for: ehrenbergHours, now: date(day: 6, hour: 9, minute: 0), calendar: calendar) == "11:00–13:30 Uhr")
        #expect(MensaOpeningHours.todayText(for: ehrenbergHours, now: date(day: 8, hour: 9, minute: 0), calendar: calendar) == "heute geschlossen")
    }

    @Test func stateOpenClosingSoonAndClosed() {
        func state(_ hour: Int, _ minute: Int, day: Int = 4) -> MensaOpeningHours.State {
            MensaOpeningHours.state(for: ehrenbergHours, now: date(day: day, hour: hour, minute: minute), calendar: calendar)
        }
        #expect(state(10, 59) == .closed)
        #expect(state(11, 0) == .open)
        #expect(state(13, 30) == .open)          // genau 30 Minuten vor Schluss: noch nicht „gleich zu“
        #expect(state(13, 31) == .closingSoon)
        #expect(state(13, 59) == .closingSoon)
        #expect(state(14, 0) == .closed)
        #expect(state(12, 0, day: 8) == .closed) // Sonntag
        #expect(MensaOpeningHours.state(for: [], now: date(day: 4, hour: 12, minute: 0), calendar: calendar) == .closed)
    }

    @Test func dinnerTextUsesClosingTimes() {
        #expect(MensaOpeningHours.dinnerText(for: cafeteriaHours) == "bis 20:00 Uhr, Freitag bis 19:30 Uhr")
        #expect(MensaOpeningHours.dinnerText(for: [OpeningHour(weekday: "mon", opensAt: "08:00", closesAt: "20:00"),
                                                   OpeningHour(weekday: "fri", opensAt: "08:00", closesAt: "20:00")]) == "bis 20:00 Uhr")
    }

    // MARK: - Favoriten

    private func makeDefaults() -> UserDefaults {
        let suite = "MensaDetailTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    @Test func favoritesAreStoredByNameAndSurviveRestart() {
        let defaults = makeDefaults()
        let store = MensaFavoriteStore(defaults: defaults)
        let dal = meal(name: "Linsen-Dal")
        #expect(!store.isFavorite(dal))

        store.setFavorite(true, for: dal)
        #expect(store.isFavorite(dal))
        // Neue Instanz, gleiche Daten: bleibt gemerkt. Groß- und Kleinschreibung spielt keine Rolle.
        #expect(MensaFavoriteStore(defaults: defaults).isFavorite(meal(name: "  linsen-dal ")))
        #expect(!MensaFavoriteStore(defaults: defaults).isFavorite(meal(name: "Pasta")))

        store.setFavorite(false, for: dal)
        #expect(!MensaFavoriteStore(defaults: defaults).isFavorite(dal))
    }

    @Test func settingFavoriteTwiceKeepsOneEntry() {
        let defaults = makeDefaults()
        let store = MensaFavoriteStore(defaults: defaults)
        let dal = meal(name: "Linsen-Dal")
        store.setFavorite(true, for: dal)
        store.setFavorite(true, for: dal)
        #expect(defaults.stringArray(forKey: MensaFavoriteStore.key)?.count == 1)
    }
}

// MARK: - Hinweise der API (Schließzeiten)

struct CanteenNoticeTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }()

    /// Berliner Zeit.
    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    /// Kalendertag als UTC-Mitternacht, wie ihn die API liefert.
    private func utcDay(_ year: Int, _ month: Int, _ day: Int) -> Date {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = .gmt
        return utc.date(from: DateComponents(year: year, month: month, day: day))!
    }

    private let hours = ["mon", "tue", "wed", "thu", "fri", "sat", "sun"].map {
        OpeningHour(weekday: $0, opensAt: "00:00", closesAt: "23:59")
    }

    private func closedNotice(kind: CanteenNotice.Kind = .closed, from: Date? = nil, until: Date? = nil) -> CanteenNotice {
        CanteenNotice(
            kind: kind,
            rawText: "Diese Einrichtung ist vom 21.12.2026 bis einschließlich 01.01.2027 geschlossen.",
            from: from ?? utcDay(2026, 12, 21), until: until ?? utcDay(2027, 1, 1)
        )
    }

    private func state(_ notice: CanteenNotice?, _ now: Date) -> MensaOpeningHours.State {
        MensaOpeningHours.state(for: hours, notice: notice, now: now, calendar: calendar)
    }

    @Test func closedNoticeInTheMiddleOverridesRegularHours() {
        let now = date(2026, 12, 28, 12)
        #expect(state(nil, now) == .open)
        #expect(state(closedNotice(), now) == .closed)
        #expect(MensaOpeningHours.todayText(for: hours, notice: closedNotice(), now: now, calendar: calendar) == LocalizedStringResource("heute geschlossen").inAppSprache)
    }

    @Test func firstAndLastDayCountAsClosed() {
        #expect(state(closedNotice(), date(2026, 12, 21, 11)) == .closed)
        #expect(state(closedNotice(), date(2027, 1, 1, 12)) == .closed)
        #expect(state(closedNotice(), date(2027, 1, 1, 23, 30)) == .closed)
    }

    @Test func dayBeforeAndAfterUseRegularLogic() {
        #expect(state(closedNotice(), date(2026, 12, 20, 12)) == .open)
        #expect(state(closedNotice(), date(2026, 12, 20, 23, 30)) != .closed)
        #expect(state(closedNotice(), date(2027, 1, 2, 0, 30)) == .open)
        #expect(MensaOpeningHours.todayText(for: hours, notice: closedNotice(), now: date(2027, 1, 2), calendar: calendar).contains("00:00–23:59"))
    }

    @Test func missingBoundIsOpen() {
        let noEnd = CanteenNotice(kind: .closed, rawText: "zu", from: utcDay(2026, 12, 21), until: nil)
        #expect(state(noEnd, date(2030, 5, 5)) == .closed)
        #expect(state(noEnd, date(2026, 12, 20)) == .open)
        let noStart = CanteenNotice(kind: .closed, rawText: "zu", from: nil, until: utcDay(2027, 1, 1))
        #expect(state(noStart, date(2020, 5, 5)) == .closed)
        #expect(state(noStart, date(2027, 1, 2)) == .open)
    }

    @Test func otherNoticeTypesDoNotChangeTheState() {
        for kind in [CanteenNotice.Kind.other, .modifiedHours] {
            let notice = closedNotice(kind: kind)
            #expect(state(notice, date(2026, 12, 28, 12)) == .open)
            #expect(MensaOpeningHours.todayText(for: hours, notice: notice, now: date(2026, 12, 28), calendar: calendar).contains("00:00–23:59"))
        }
    }

    @Test func noNoticeKeepsTheState() {
        #expect(state(nil, date(2026, 12, 28, 12)) == .open)
    }

    @Test func berlinDayJustAfterMidnightCounts() {
        // 22.12. 00:30 in Berlin ist noch der 21.12. in UTC; 01.01. 00:30 Berlin ist 31.12. 23:30 UTC.
        #expect(state(closedNotice(from: utcDay(2026, 12, 22), until: utcDay(2026, 12, 22)), date(2026, 12, 22, 0, 30)) == .closed)
        #expect(state(closedNotice(from: utcDay(2026, 12, 22)), date(2026, 12, 21, 23, 30)) != .closed)
        #expect(state(closedNotice(), date(2026, 12, 21, 0, 30)) == .closed)
        // Ende: 02.01. 00:30 Berlin ist UTC noch der 01.01., aber ein neuer Berliner Tag.
        #expect(state(closedNotice(), date(2027, 1, 2, 0, 30)) == .open)
    }

    @Test func noticeIsOverAfterItsLastDay() {
        #expect(!closedNotice().isOver(on: date(2027, 1, 1, 23, 59), calendar: calendar))
        #expect(closedNotice().isOver(on: date(2027, 1, 2, 0, 1), calendar: calendar))
        #expect(!closedNotice(kind: .other).isOver(on: date(2030, 1, 1), calendar: calendar))
    }

    @Test func statusChipOfTheMensaScreenFollowsTheNotice() {
        let canteen = Canteen(rscId: 46, name: "Mensa Ehrenberg", hasMenu: true, city: nil, address: nil, openingHours: hours, notice: closedNotice())
        let now = date(2026, 12, 28, 12)
        let info = MensaStatus.chip(for: .mensaEhrenberg, canteens: [canteen], day: now, mealtime: .lunch, now: now, calendar: calendar)
        #expect(info?.variant == .dangerSoft)
        let later = date(2027, 1, 4, 12)
        let open = MensaStatus.chip(for: .mensaEhrenberg, canteens: [canteen], day: later, mealtime: .lunch, now: later, calendar: calendar)
        #expect(open?.variant != .dangerSoft)
    }

    @Test @MainActor func widgetSnapshotKnowsTheClosure() {
        var snapshot = WidgetSnapshot()
        let canteens = MensaVenue.allCases.map {
            Canteen(rscId: nil, name: $0.apiName, hasMenu: true, city: nil, address: nil, openingHours: hours, notice: closedNotice())
        }
        WidgetMensaPflege.uebernehmeOeffnungszeiten(canteens, in: &snapshot)
        #expect(snapshot.mensen.allSatisfy { $0.schliessung == WidgetSchliessung(von: "2026-12-21", bis: "2027-01-01") })
        #expect(MensaWidgetPhasen.zeiten(.mensaEhrenberg, am: date(2026, 12, 28), in: snapshot) == nil)
        #expect(MensaWidgetPhasen.zeiten(.mensaEhrenberg, am: date(2027, 1, 2), in: snapshot) != nil)
        // Ältere Stände ohne `schliessung` lassen sich weiter lesen.
        #expect(snapshot.mensen.first.map { $0.schliessung != nil } == true)
    }

    // MARK: Decodierung

    @Test func decodesCanteensWithNotice() throws {
        let json = """
        {"object":"list","url":"/v1/mensa/canteens","has_more":false,"total_count":3,"data":[
          {"object":"canteen","rscId":46,"name":"Mensa Ehrenberg","hasMenu":true,"city":"Ilmenau","address":null,
           "openingHours":[{"weekday":"mon","opensAt":"11:00","closesAt":"14:00"}],
           "notice":{"rawText":"Diese Einrichtung ist vom 21.12.2026 bis einschließlich 01.01.2027 geschlossen.",
                     "noticeType":"closed","parsedFrom":"2026-12-21T00:00:00.000Z","parsedUntil":"2027-01-01T00:00:00.000Z"}},
          {"object":"canteen","rscId":53,"name":"Cafeteria Mensa Ehrenberg","hasMenu":true,"city":"Ilmenau","address":null,
           "openingHours":[],"notice":null},
          {"object":"canteen","rscId":55,"name":"Cafeteria NANOteria","hasMenu":true,"city":null,"address":null,
           "openingHours":[],
           "notice":{"rawText":"Ab 11:30 Uhr.","noticeType":"modified_hours","parsedFrom":null,"parsedUntil":null}}
        ]}
        """
        let canteens = try MensaService.canteens(from: Data(json.utf8))
        #expect(canteens.count == 3)
        let notice = try #require(canteens[0].notice)
        #expect(notice.kind == .closed)
        #expect(notice.rawText.hasPrefix("Diese Einrichtung"))
        #expect(notice.from == utcDay(2026, 12, 21))
        #expect(notice.until == utcDay(2027, 1, 1))
        #expect(canteens[1].notice == nil)
        #expect(canteens[2].notice?.kind == .modifiedHours)
        #expect(canteens[2].notice?.from == nil)
    }

    @Test func decodesNoticeDatesWithoutFractionalSeconds() throws {
        let json = """
        {"object":"list","url":"/v1/mensa/canteens","has_more":false,"total_count":3,"data":[{"object":"canteen","rscId":1,"name":"X","hasMenu":false,"openingHours":[],
          "notice":{"rawText":"t","noticeType":"unbekannt","parsedFrom":"2026-12-21T00:00:00Z","parsedUntil":null}}]}
        """
        let notice = try #require(try MensaService.canteens(from: Data(json.utf8)).first?.notice)
        #expect(notice.kind == .other)
        #expect(notice.from == utcDay(2026, 12, 21))
    }
}

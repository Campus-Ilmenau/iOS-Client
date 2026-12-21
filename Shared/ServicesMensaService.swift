//
//  MensaService.swift
//  Campus Ilmenau
//
//  Created by Kai Gothe on 26.10.26.
//

import Foundation
import Combine

/// Service für die Kommunikation mit der Campus-Ilmenau Mensa-API
@MainActor
class MensaService: ObservableObject {
    
    // MARK: - Published Properties
    @Published var meals: [MensaMeal] = []
    @Published var canteens: [Canteen] = []
    @Published var isLoading = false
    @Published var errorMessage: String?
    
    // MARK: - Properties
    private let baseURL: String
    private let session: URLSession
    /// Sprache der Anfragen. Wird bei jeder Anfrage neu gelesen, damit ein Wechsel sofort gilt.
    private let language: () -> AppLanguage
    
    // MARK: - Initialization
    init(
        baseURL: String = APIUmgebung.baseURL,
        session: URLSession = .shared,
        language: @escaping () -> AppLanguage = { .current }
    ) {
        self.baseURL = baseURL
        self.session = session
        self.language = language
    }
    
    // MARK: - Public Methods
    
    /// Lädt den Speiseplan für heute
    func fetchTodaysMeals(canteenId: Int? = nil) async throws {
        try await fetchMeals(period: .today, canteenId: canteenId)
    }
    
    /// Lädt den Speiseplan für die aktuelle Woche
    func fetchWeekMeals(canteenId: Int? = nil) async throws {
        try await fetchMeals(period: .week, canteenId: canteenId)
    }
    
    /// Lädt den Speiseplan für ein bestimmtes Datum
    func fetchMeals(date: Date, canteenId: Int? = nil) async throws {
        try await fetchMeals(period: .date(date), canteenId: canteenId)
    }
    
    /// Lädt alle verfügbaren Mensen/Standorte
    func fetchCanteens() async throws {
        isLoading = true
        errorMessage = nil
        
        do {
            let url = URL(string: "\(baseURL)/v1/mensa/canteens")!
            let response: ListResponse<APICanteen> = try await performRequest(url: url)
            
            self.canteens = response.data.map(Self.canteen(from:))
            isLoading = false
        } catch {
            isLoading = false
            errorMessage = error.localizedDescription
            throw error
        }
    }
    
    // MARK: - Private Methods
    
    private func fetchMeals(period: Period, canteenId: Int?) async throws {
        isLoading = true
        errorMessage = nil
        
        do {
            guard let url = Self.mealsURL(baseURL: baseURL, period: period, canteenId: canteenId, language: language()) else {
                throw MensaAPIError.invalidURL
            }
            
            let response: ListResponse<APIMeal> = try await performRequest(url: url)
            
            self.meals = response.data.map(Self.meal(from:))
            isLoading = false
        } catch {
            isLoading = false
            errorMessage = error.localizedDescription
            throw error
        }
    }
    
    private func performRequest<T: Decodable>(url: URL) async throws -> T {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        
        let (data, response) = try await session.data(for: request)
        
        guard let httpResponse = response as? HTTPURLResponse else {
            throw MensaAPIError.invalidResponse
        }
        
        guard (200...299).contains(httpResponse.statusCode) else {
            // Versuche Error-Response zu dekodieren
            if let errorResponse = try? JSONDecoder().decode(APIErrorResponse.self, from: data) {
                throw MensaAPIError.apiError(code: errorResponse.error.code, message: errorResponse.error.message)
            }
            throw MensaAPIError.httpError(statusCode: httpResponse.statusCode)
        }
        
        do {
            return try Self.decoder().decode(T.self, from: data)
        } catch {
            throw MensaAPIError.decodingError(error)
        }
    }
    
    /// Die einzige Stelle, die `lang` anhängt: Jede URL unter `/v1/mensa` und `/v1/mensa/codes` trägt es, auch bei `de`.
    /// Es gibt kein `Accept-Language`. Die Historie (`/v1/mensa/dishes/...`), `canteens` und `like-request` kennen
    /// `lang` nicht. Eine Suche (`q`) braucht kein `lang`: Ohne es werden deutsche und englische Titel durchsucht, mit
    /// `lang=en&q=Pilz` ergibt es 0 Treffer (gegen Dev geprüft). Die App hat keine Mensa-Suche.
    nonisolated static func url(baseURL: String, path: String, queryItems: [URLQueryItem], language: AppLanguage) -> URL? {
        var items = queryItems
        if path == "/v1/mensa" || path == "/v1/mensa/codes" {
            items.removeAll { $0.name == "lang" }
            items.append(URLQueryItem(name: "lang", value: language.apiCode))
        }
        var components = URLComponents(string: baseURL + path)
        components?.queryItems = items.isEmpty ? nil : items
        return components?.url
    }

    nonisolated static func mealsURL(baseURL: String, period: Period, canteenId: Int?, language: AppLanguage) -> URL? {
        var queryItems: [URLQueryItem] = []

        // Datum/Period
        switch period {
        case .today:
            queryItems.append(URLQueryItem(name: "period", value: "today"))
        case .week:
            queryItems.append(URLQueryItem(name: "period", value: "week"))
        case .date(let date):
            let dateFormatter = DateFormatter()
            dateFormatter.locale = Locale(identifier: "en_US_POSIX")
            dateFormatter.dateFormat = "yyyy-MM-dd"
            queryItems.append(URLQueryItem(name: "date", value: dateFormatter.string(from: date)))
        }

        // Canteen-Filter
        if let canteenId = canteenId {
            queryItems.append(URLQueryItem(name: "canteen", value: String(canteenId)))
        }

        // Limit erhöhen (max 100)
        queryItems.append(URLQueryItem(name: "per_page", value: "100"))

        return url(baseURL: baseURL, path: "/v1/mensa", queryItems: queryItems, language: language)
    }

    nonisolated static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .custom(decodeDate)
        return decoder
    }

    /// ISO-8601 mit und ohne Sekundenbruchteile: Die API schickt `2026-12-21T00:00:00.000Z`, das `.iso8601` nicht liest.
    nonisolated private static func decodeDate(_ decoder: Decoder) throws -> Date {
        let text = try decoder.singleValueContainer().decode(String.self)
        let formatter = ISO8601DateFormatter()
        if let date = formatter.date(from: text) { return date }
        formatter.formatOptions.insert(.withFractionalSeconds)
        if let date = formatter.date(from: text) { return date }
        throw DecodingError.dataCorrupted(
            DecodingError.Context(codingPath: decoder.codingPath, debugDescription: "Ungültiges Datum: \(text)")
        )
    }

    /// Liest die Antwort von `GET /v1/mensa/canteens`, inklusive Hinweis (`notice`).
    nonisolated static func canteens(from data: Data) throws -> [Canteen] {
        try decoder().decode(ListResponse<APICanteen>.self, from: data).data.map(canteen(from:))
    }

    fileprivate nonisolated static func canteen(from api: APICanteen) -> Canteen {
        Canteen(
            rscId: api.rscId,
            name: api.name,
            hasMenu: api.hasMenu,
            city: api.city,
            address: api.address,
            openingHours: api.openingHours,
            notice: api.notice.map {
                CanteenNotice(kind: CanteenNotice.Kind(apiValue: $0.noticeType), rawText: $0.rawText, from: $0.parsedFrom, until: $0.parsedUntil)
            }
        )
    }

    /// Liest die Antwort von `GET /v1/mensa`. Fehlt `translated` (älterer API-Stand), gilt `false`.
    nonisolated static func meals(from data: Data) throws -> [MensaMeal] {
        try decoder().decode(ListResponse<APIMeal>.self, from: data).data.map(meal(from:))
    }

    /// Ein Gericht der API als Gericht der App. Titel, Gruppe, Komponenten und Namen der Codes stehen so, wie sie kommen
    /// (je Feld Deutsch oder Englisch); Allergene und Symbole tragen zusätzlich ihr sprachunabhängiges Kürzel.
    fileprivate nonisolated static func meal(from apiMeal: APIMeal) -> MensaMeal {
        MensaMeal(
            id: apiMeal.id,
            category: apiMeal.mealGroup ?? LocalizedStringResource("Gericht", table: "Shared").inAppSprache,
            name: apiMeal.title,
            description: Self.formatComponents(apiMeal.components),
            price: MensaMealPrice(
                student: apiMeal.price?.student,
                staff: apiMeal.price?.staff,
                guest: apiMeal.price?.guest,
                currency: apiMeal.price?.currency ?? "€"
            ),
            allergies: apiMeal.allergenCodes.compactMap { $0.name },
            badges: Self.determineBadges(from: apiMeal),
            additives: apiMeal.additiveCodes.compactMap { $0.name },
            categories: apiMeal.symbolCodes.compactMap { $0.name },
            co2GramPerPortion: apiMeal.co2GramPerPortion,
            components: apiMeal.components.map { component in
                MensaMealComponent(
                    name: component.name,
                    codes: component.codes.compactMap { $0.name },
                    codeRefs: component.codes.map { MensaCodeRef(code: $0.code, name: $0.name) }
                )
            },
            canteenName: apiMeal.canteen.name,
            date: apiMeal.date,
            translated: apiMeal.translated ?? false,
            allergenCodes: apiMeal.allergenCodes.map { MensaCodeRef(code: $0.code, name: $0.name) },
            additiveCodes: apiMeal.additiveCodes.map { MensaCodeRef(code: $0.code, name: $0.name) },
            symbolCodes: apiMeal.symbolCodes.map { MensaCodeRef(code: $0.code, name: $0.name) }
        )
    }

    private nonisolated static func formatComponents(_ components: [APIComponent]) -> String? {
        guard !components.isEmpty else { return nil }
        return components.map { $0.name }.joined(separator: ", ")
    }
    
    private nonisolated static func determineBadges(from meal: APIMeal) -> [String] {
        var badges: [String] = []
        
        if meal.flags.vegan {
            badges.append("Vegan")
        }
        if meal.flags.vegetarian {
            badges.append("Vegetarisch")
        }
        
        // Bio-Symbol prüfen
        if meal.symbolCodes.contains(where: { $0.code.lowercased().contains("bio") }) {
            badges.append("Bio")
        }
        
        return badges
    }
}

// MARK: - Period Enum
extension MensaService {
    nonisolated enum Period {
        case today
        case week
        case date(Date)
    }
}

// MARK: - API Response Models

/// List-Envelope für API-Responses
private struct ListResponse<T: Decodable>: Decodable {
    let object: String
    let url: String
    let hasMore: Bool
    let totalCount: Int
    let data: [T]
}

/// API-Model für ein Meal
private struct APIMeal: Decodable {
    let id: String
    let object: String
    let canteen: APICanteenInfo
    let date: Date
    let mealGroup: String?
    let title: String
    let dishId: String?
    /// Fehlt bei älteren API-Ständen: dann `false`.
    let translated: Bool?
    let isActive: Bool
    let lastSeenAt: Date
    let additiveCodes: [APICode]
    let allergenCodes: [APICode]
    let symbolCodes: [APICode]
    let flags: APIFlags
    let co2GramPerPortion: Double?
    let likeCount: Int?
    let feedbackUrl: String?
    let sourceMealKey: String?
    let productionDate: Date?
    let price: APIPrice?
    let components: [APIComponent]
    let createdAt: Date
    let updatedAt: Date
}

/// Canteen-Info im Meal
private struct APICanteenInfo: Decodable {
    let rscId: Int?
    let name: String
    let city: String?
    let address: String?
    let latitude: Double?
    let longitude: Double?
}

/// Preis-Struktur
private struct APIPrice: Decodable {
    let student: Double?
    let staff: Double?
    let guest: Double?
    let currency: String
}

/// Code (Zusatzstoff/Allergen/Symbol)
private struct APICode: Decodable {
    let code: String
    let name: String?
    let description: String?
}

/// Flags (Ernährungsform, etc.)
private struct APIFlags: Decodable {
    let vegetarian: Bool
    let vegan: Bool
    let pork: Bool
    let beef: Bool
    let poultry: Bool
    let fish: Bool
    let garlic: Bool
    let alcohol: Bool
}

/// Komponente eines Gerichts
private struct APIComponent: Decodable {
    let name: String
    let codes: [APICode]
}

/// Canteen/Standort
private struct APICanteen: Decodable {
    let object: String
    let rscId: Int?
    let name: String
    let hasMenu: Bool
    let city: String?
    let address: String?
    let latitude: Double?
    let longitude: Double?
    let seatingCapacity: Int?
    let infoPageUrl: String?
    let openingHours: [OpeningHour]
    let notice: Notice?
}

/// Öffnungszeiten
struct OpeningHour: Codable {
    let weekday: String
    let opensAt: String
    let closesAt: String
}

/// Hinweis
private struct Notice: Decodable {
    let rawText: String
    let noticeType: String
    let parsedFrom: Date?
    let parsedUntil: Date?
}

/// Error-Response
private struct APIErrorResponse: Decodable {
    let error: APIError
    
    struct APIError: Decodable {
        let type: String
        let code: String
        let message: String
        let param: String?
        let requestId: String?
    }
}

// MARK: - App Models (Public)

/// Canteen-Model für die App
struct Canteen: Identifiable {
    let id: Int?
    let rscId: Int?
    let name: String
    let hasMenu: Bool
    let city: String?
    let address: String?
    let openingHours: [OpeningHour]
    /// Hinweis der API (Schließzeit, geänderte Zeiten, Info); `nil` ohne Hinweis.
    let notice: CanteenNotice?
    
    init(rscId: Int?, name: String, hasMenu: Bool, city: String?, address: String?, openingHours: [OpeningHour], notice: CanteenNotice? = nil) {
        self.id = rscId
        self.rscId = rscId
        self.name = name
        self.hasMenu = hasMenu
        self.city = city
        self.address = address
        self.openingHours = openingHours
        self.notice = notice
    }
}

/// Hinweis zu einer Mensa. `from` und `until` sind Kalendertage (UTC 00:00 aus der API), beide einschließlich;
/// fehlt eine Grenze, ist sie offen.
nonisolated struct CanteenNotice: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case closed
        case modifiedHours
        case other

        init(apiValue: String) {
            switch apiValue {
            case "closed": self = .closed
            case "modified_hours": self = .modifiedHours
            default: self = .other
            }
        }
    }

    let kind: Kind
    let rawText: String
    let from: Date?
    let until: Date?

    /// Gilt der Hinweis am Kalendertag von `day` (in der Zeitzone von `calendar`, standardmäßig Berlin)?
    func covers(_ day: Date, calendar: Calendar = EventKalender.kalender) -> Bool {
        Self.covers(day: Self.dayKey(day, calendar: calendar), from: from.map(Self.utcKey), until: until.map(Self.utcKey))
    }

    /// Schließt die Mensa am Tag wegen dieses Hinweises? Nur `closed` ändert den Status.
    func closes(on day: Date, calendar: Calendar = EventKalender.kalender) -> Bool {
        kind == .closed && covers(day, calendar: calendar)
    }

    /// Ist ein Schließ-Hinweis schon vorbei (der Tag liegt nach `until`)? Dann ist er keine Anzeige mehr wert.
    func isOver(on day: Date, calendar: Calendar = EventKalender.kalender) -> Bool {
        guard kind == .closed, let until else { return false }
        return Self.dayKey(day, calendar: calendar) > Self.utcKey(until)
    }

    /// Kernvergleich auf `yyyy-MM-dd`-Texten (sortieren wie die Tage); Grenzen sind einschließlich, `nil` ist offen.
    /// Auch der Widget-Speicher nutzt ihn, damit die Regel nur einmal steht.
    static func covers(day: String, from: String?, until: String?) -> Bool {
        if let from, day < from { return false }
        if let until, day > until { return false }
        return true
    }

    static func utcKey(_ date: Date) -> String {
        EventKalender.utcDatum(date)
    }

    static func dayKey(_ date: Date, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}

// MARK: - Error Handling

enum MensaAPIError: LocalizedError {
    case invalidURL
    case invalidResponse
    case httpError(statusCode: Int)
    case apiError(code: String, message: String)
    case decodingError(Error)
    case networkError(Error)
    
    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return LocalizedStringResource("Ungültige API-URL", table: "Shared").inAppSprache
        case .invalidResponse:
            return LocalizedStringResource("Ungültige Server-Antwort", table: "Shared").inAppSprache
        case .httpError(let statusCode):
            return LocalizedStringResource("HTTP-Fehler: \(statusCode)", table: "Shared").inAppSprache
        case .apiError(let code, let message):
            return LocalizedStringResource("API-Fehler (\(code)): \(message)", table: "Shared").inAppSprache
        case .decodingError(let error):
            return LocalizedStringResource("Fehler beim Dekodieren: \(error.localizedDescription)", table: "Shared").inAppSprache
        case .networkError(let error):
            return LocalizedStringResource("Netzwerk-Fehler: \(error.localizedDescription)", table: "Shared").inAppSprache
        }
    }
}

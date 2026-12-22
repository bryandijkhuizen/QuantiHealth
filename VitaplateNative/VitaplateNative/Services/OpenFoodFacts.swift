import Foundation

/// Reads answers from Open Food Facts. Numbers can arrive as numbers or as text, and any field can be missing.
enum OpenFoodFactsParser {
    /// The answer to a barcode request. `nil` when Open Food Facts does not have the product.
    static func product(from data: Data, barcode: String) throws -> DatabaseFood? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw FoodDatabaseError.unavailable
        }
        guard let product = root["product"] as? [String: Any] else { return nil }
        return food(from: product, fallbackCode: barcode)
    }

    /// The products of a search that have a name and energy. The rest is of no use in a list.
    static func products(fromSearch data: Data) throws -> [DatabaseFood] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let products = root["products"] as? [[String: Any]]
        else { throw FoodDatabaseError.unavailable }
        return products.compactMap { food(from: $0, fallbackCode: nil) }.filter { !$0.name.isEmpty && $0.kcal != nil }
    }

    static func food(from product: [String: Any], fallbackCode: String?) -> DatabaseFood? {
        guard let code = text(product["code"]).nonEmpty ?? fallbackCode else { return nil }
        let nutriments = product["nutriments"] as? [String: Any] ?? [:]
        func value(_ key: String) -> Double? { number(nutriments[key + "_100g"]) }

        let kilojoules = value("energy-kj") ?? value("energy")
        let units = [product["product_quantity_unit"], product["serving_quantity_unit"]].map { text($0).lowercased() }
        let serving = number(product["serving_quantity"]).flatMap { (1...2000).contains($0) ? $0 : nil }

        return DatabaseFood(
            code: code,
            name: text(product["product_name"]),
            brand: text(product["brands"]).split(separator: ",").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? "",
            unit: units.contains(where: { ["ml", "cl", "dl", "l"].contains($0) }) ? .millilitre : .gram,
            kcal: value("energy-kcal") ?? kilojoules.map { ($0 / 4.184).rounded() },
            protein: value("proteins"),
            carbs: value("carbohydrates"),
            fat: value("fat"),
            saturatedFat: value("saturated-fat"),
            fibre: value("fiber"),
            salt: value("salt") ?? value("sodium").map { $0 * 2.5 },
            serving: serving
        )
    }

    private static func text(_ any: Any?) -> String {
        (any as? String ?? (any as? NSNumber)?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func number(_ any: Any?) -> Double? {
        let value: Double?
        if let string = any as? String {
            value = Double(string.replacingOccurrences(of: ",", with: "."))
        } else {
            value = (any as? NSNumber)?.doubleValue
        }
        guard let value, value.isFinite, value >= 0 else { return nil }
        return value
    }
}

private extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}

/// Open Food Facts, by its own rules: an honest User-Agent, a limit on requests per minute,
/// no search on every keystroke, and answers kept so the same question is not asked twice.
actor OpenFoodFacts: FoodDatabase {
    static let fields = "code,product_name,brands,nutriments,serving_quantity,serving_quantity_unit,product_quantity_unit"

    private let session: URLSession
    private let userAgent: String
    private let locale: Locale
    // Open Food Facts allows 15 product reads and 10 searches per minute. Stay a little under.
    private var productBudget = RequestBudget(limit: 12)
    private var searchBudget = RequestBudget(limit: 8)
    private var searches: [String: [DatabaseFood]] = [:]
    private var products: [String: DatabaseFood?] = [:]

    init(session: URLSession? = nil, userAgent: String = OpenFoodFacts.userAgent(), locale: Locale = .current) {
        if let session {
            self.session = session
        } else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForRequest = 10
            configuration.waitsForConnectivity = false
            self.session = URLSession(configuration: configuration)
        }
        self.userAgent = userAgent
        self.locale = locale
    }

    /// "Vitaplate/0.1.0 (contact)", the form Open Food Facts asks for.
    /// The contact address comes from `VPContactEmail` in Info.plist.
    static func userAgent(bundle: Bundle = .main) -> String {
        userAgent(
            version: bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
            contact: bundle.object(forInfoDictionaryKey: "VPContactEmail") as? String ?? ""
        )
    }

    static func userAgent(version: String, contact: String) -> String {
        let app = version.isEmpty ? "Vitaplate" : "Vitaplate/\(version)"
        return "\(app) (\(contact.isEmpty ? "iOS" : contact))"
    }

    static func productURL(barcode: String) -> URL {
        var components = URLComponents(string: "https://world.openfoodfacts.org/api/v3/product/\(barcode)")!
        components.queryItems = [URLQueryItem(name: "fields", value: fields)]
        return components.url!
    }

    static func searchURL(query: String, locale: Locale) -> URL {
        var components = URLComponents(string: "https://world.openfoodfacts.org/cgi/search.pl")!
        components.queryItems = [
            URLQueryItem(name: "search_terms", value: query),
            URLQueryItem(name: "search_simple", value: "1"),
            URLQueryItem(name: "action", value: "process"),
            URLQueryItem(name: "json", value: "1"),
            URLQueryItem(name: "page_size", value: "20"),
            URLQueryItem(name: "fields", value: fields),
            URLQueryItem(name: "lc", value: locale.language.languageCode?.identifier ?? "en"),
        ] + (locale.region.map { [URLQueryItem(name: "cc", value: $0.identifier.lowercased())] } ?? [])
        return components.url!
    }

    func product(barcode: String) async throws -> DatabaseFood? {
        guard let code = Barcode.normalised(barcode) else { return nil }
        if let known = products[code] { return known }
        guard productBudget.take() else { throw FoodDatabaseError.busy }
        let (data, status) = try await get(Self.productURL(barcode: code))
        // An unknown code comes back as 404 with a normal answer in the body.
        let product = status == 404 ? nil : try OpenFoodFactsParser.product(from: data, barcode: code)
        products[code] = .some(product)
        return product
    }

    func search(_ query: String) async throws -> [DatabaseFood] {
        let key = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard key.count >= 2 else { return [] }
        if let known = searches[key] { return known }
        guard searchBudget.take() else { throw FoodDatabaseError.busy }
        let (data, _) = try await get(Self.searchURL(query: key, locale: locale))
        let found = try OpenFoodFactsParser.products(fromSearch: data)
        searches[key] = found
        return found
    }

    private func get(_ url: URL) async throws -> (Data, Int) {
        var request = URLRequest(url: url)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let data: Data, response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw FoodDatabaseError.offline
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        switch status {
        case 200, 404: return (data, status)
        case 429: throw FoodDatabaseError.busy
        default: throw FoodDatabaseError.unavailable
        }
    }
}

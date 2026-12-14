import Foundation
import Observation

struct WeatherReading: Codable, Equatable {
    let temperature: Double
    let code: Int
    let isNight: Bool
    let condition: String

    var symbol: String {
        switch code {
        case 113: isNight ? "moon.stars" : "sun.max"
        case 116: isNight ? "cloud.moon" : "cloud.sun"
        case 119, 122: "cloud"
        case 143, 248, 260: "cloud.fog"
        case 176, 185, 263, 266, 293, 296, 353: "cloud.drizzle"
        case 182, 281, 284, 311, 314, 317, 320, 350, 362, 365, 374, 377: "cloud.sleet"
        case 299, 302, 305, 308, 356, 359: "cloud.rain"
        case 179, 227, 230, 323, 326, 329, 332, 335, 338, 368, 371: "cloud.snow"
        case 200, 386, 389, 392, 395: "cloud.bolt.rain"
        default: "questionmark.circle"
        }
    }
}

enum WttrWeather {
    private struct Response: Decodable {
        let currentCondition: [Condition]

        enum CodingKeys: String, CodingKey {
            case currentCondition = "current_condition"
        }
    }

    private struct Condition: Decodable {
        struct Field: Decodable {
            let value: String
        }

        let temperature: String
        let weatherCode: String
        let weatherDesc: [Field]?
        let weatherIconUrl: [Field]?

        enum CodingKeys: String, CodingKey {
            case temperature = "temp_C"
            case weatherCode, weatherDesc, weatherIconUrl
        }
    }

    static func currentWeather(for location: String) async throws -> WeatherReading {
        let allowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/+;"))
        guard let encodedLocation = location.addingPercentEncoding(withAllowedCharacters: allowed) else {
            throw URLError(.badURL)
        }

        var components = URLComponents()
        components.scheme = "https"
        components.host = "wttr.in"
        components.percentEncodedPath = "/" + encodedLocation
        components.queryItems = [URLQueryItem(name: "format", value: "j2")]
        guard let url = components.url else { throw URLError(.badURL) }

        let request = URLRequest(url: url, timeoutInterval: 15)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }

        let payload = try JSONDecoder().decode(Response.self, from: data)
        guard let current = payload.currentCondition.first,
              let temperature = Double(current.temperature), temperature.isFinite,
              let code = Int(current.weatherCode)
        else { throw URLError(.cannotParseResponse) }

        return WeatherReading(
            temperature: temperature,
            code: code,
            isNight: current.weatherIconUrl?.first?.value.contains("_night.") == true,
            condition: current.weatherDesc?.first?.value ?? "Unknown conditions"
        )
    }
}

@MainActor
@Observable
final class WeatherModel {
    enum Status: Equatable {
        case loading
        case current(WeatherReading)
        case stale(WeatherReading)
        case unavailable
    }

    private struct CachedReading: Codable, Equatable {
        let location: String
        let reading: WeatherReading
    }

    private struct SavedCity: Decodable {
        let name: String
        let admin1: String?
        let country: String?

        var query: String {
            var parts = [name]
            for part in [admin1, country].compactMap({ $0 }) where !part.isEmpty {
                if !parts.contains(where: { $0.caseInsensitiveCompare(part) == .orderedSame }) {
                    parts.append(part)
                }
            }
            return parts.joined(separator: ", ")
        }
    }

    private(set) var location = "Saint Petersburg, Russia"
    private(set) var status: Status = .loading

    private let defaults: UserDefaults
    private let locationKey = "weatherLocationName"
    private let cacheKey = "weatherCachedReading"
    @ObservationIgnored private var cachedReading: CachedReading?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let saved = defaults.string(forKey: locationKey), !saved.isEmpty {
            location = saved
        } else if let data = defaults.data(forKey: "weatherLocation"),
                  let oldCity = try? JSONDecoder().decode(SavedCity.self, from: data) {
            location = oldCity.query
            defaults.set(location, forKey: locationKey)
        }
        if let data = defaults.data(forKey: cacheKey) {
            cachedReading = try? JSONDecoder().decode(CachedReading.self, from: data)
        }
        status = initialStatus(for: location)
    }

    func select(_ newLocation: String) {
        let name = newLocation.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != location else { return }
        location = name
        status = initialStatus(for: name)
        defaults.set(name, forKey: locationKey)
    }

    private func initialStatus(for location: String) -> Status {
        guard let cachedReading, cachedReading.location == location else { return .loading }
        return .stale(cachedReading.reading)
    }

    func refresh(for requestedLocation: String) async {
        while !Task.isCancelled, requestedLocation == location {
            do {
                let reading = try await WttrWeather.currentWeather(for: requestedLocation)
                guard !Task.isCancelled, requestedLocation == location else { return }
                status = .current(reading)
                let snapshot = CachedReading(location: requestedLocation, reading: reading)
                if snapshot != cachedReading, let data = try? JSONEncoder().encode(snapshot) {
                    cachedReading = snapshot
                    defaults.set(data, forKey: cacheKey)
                }
            } catch {
                guard !Task.isCancelled, requestedLocation == location else { return }
                switch status {
                case .current(let reading), .stale(let reading): status = .stale(reading)
                case .loading, .unavailable: status = .unavailable
                }
            }

            try? await Task.sleep(for: .seconds(15 * 60))
        }
    }
}

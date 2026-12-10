//
//  TeslaAPIClient.swift
//  WiggleRoom
//

import Foundation

enum TeslaAPIError: Error, Equatable {
    /// MyTeslaMate refused the token (401/403): wrong, renewed or revoked.
    case invalidToken
    /// The MyTeslaMate account is out of credits or has hit its own daily
    /// cap (402).
    case outOfCredits
    /// The car is asleep or out of signal (408). Not a failure: the next
    /// poll tries again, and nothing here ever wakes it.
    case vehicleAsleep
    /// The car has no data Tesla could report yet.
    case noData
    case rateLimited(retryAfter: TimeInterval?)
    case http(status: Int)
    case decoding
    case network(String)
}

/// A minimal HTTPS client for Tesla's Fleet API, reached through the
/// MyTeslaMate proxy (`api.myteslamate.com`).
///
/// The proxy takes one bearer token, issued on myteslamate.com after the
/// owner signs in with Tesla there, and forwards Fleet API paths unchanged.
/// That spares the owner registering their own Tesla developer app, hosting
/// a public key and managing OAuth refreshes. MyTeslaMate bills its credits
/// per request, a fraction of a penny per odometer read.
///
/// Odometer reads try `vehicle_data_cached` first, which Tesla documents as
/// working while the car sleeps and never waking it. If the proxy doesn't
/// offer that path, they fall back to `vehicle_data` limited to
/// `vehicle_state`, which answers 408 for a sleeping car rather than waking
/// it. The wake-up command is never sent.
nonisolated struct TeslaAPIClient {
    static let defaultBaseURL = URL(string: "https://api.myteslamate.com")!

    private let token: String
    private let baseURL: URL
    private let session: URLSession

    init(token: String, baseURL: URL = TeslaAPIClient.defaultBaseURL, session: URLSession = .shared) {
        self.token = token
        self.baseURL = baseURL
        self.session = session
    }

    func fetchVehicles() async throws -> [TeslaVehicle] {
        let envelope: TeslaEnvelope<[TeslaVehicle]> = try await get("/api/1/vehicles")
        return envelope.response
    }

    /// The odometer in miles (the Fleet API's unit whatever the car's display
    /// says), dated by the vehicle's own timestamp when it reports one.
    ///
    /// `preferCached` is false once this process has learned the proxy
    /// doesn't serve the cached path, so later reads don't pay for a request
    /// that can only fail.
    func fetchOdometer(vin: String, preferCached: Bool) async throws -> (reading: TeslaOdometerReading, usedCached: Bool) {
        if preferCached {
            do {
                let data: TeslaEnvelope<TeslaVehicleData> = try await get("/api/1/vehicles/\(vin)/vehicle_data_cached")
                return (try Self.odometer(from: data.response), true)
            } catch TeslaAPIError.http(let status) where [404, 405, 412, 501].contains(status) {
                // Not offered here: fall through to the live read.
            }
        }
        let data: TeslaEnvelope<TeslaVehicleData> = try await get(
            "/api/1/vehicles/\(vin)/vehicle_data",
            query: [URLQueryItem(name: "endpoints", value: "vehicle_state")]
        )
        return (try Self.odometer(from: data.response), false)
    }

    private static func odometer(from data: TeslaVehicleData) throws -> TeslaOdometerReading {
        guard let state = data.vehicleState, let odometer = state.odometer else {
            throw TeslaAPIError.noData
        }
        let date = state.timestamp.map { Date(timeIntervalSince1970: $0 / 1000) } ?? .now
        return TeslaOdometerReading(miles: odometer, date: min(date, .now))
    }

    private func get<T: Decodable>(_ path: String, query: [URLQueryItem] = []) async throws -> T {
        var components = URLComponents(url: baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { components.queryItems = query }
        var request = URLRequest(url: components.url!)
        request.httpMethod = "GET"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw TeslaAPIError.network(error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else {
            throw TeslaAPIError.network("No HTTP response received")
        }

        switch http.statusCode {
        case 200..<300:
            break
        case 401, 403:
            throw TeslaAPIError.invalidToken
        case 402:
            throw TeslaAPIError.outOfCredits
        case 408:
            throw TeslaAPIError.vehicleAsleep
        case 429:
            throw TeslaAPIError.rateLimited(retryAfter: http.value(forHTTPHeaderField: "Retry-After").flatMap(TimeInterval.init))
        default:
            throw TeslaAPIError.http(status: http.statusCode)
        }

        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw TeslaAPIError.decoding
        }
    }
}

/// Fleet API responses wrap their payload in `{"response": …}`.
nonisolated struct TeslaEnvelope<T: Decodable>: Decodable {
    let response: T
}

nonisolated struct TeslaVehicle: Decodable, Equatable {
    let vin: String
    let displayName: String?
    /// "online", "asleep" or "offline".
    let state: String?

    enum CodingKeys: String, CodingKey {
        case vin
        case displayName = "display_name"
        case state
    }
}

nonisolated struct TeslaVehicleData: Decodable {
    let vehicleState: VehicleState?

    struct VehicleState: Decodable {
        let odometer: Double?
        /// Milliseconds since 1970.
        let timestamp: Double?
    }

    enum CodingKeys: String, CodingKey {
        case vehicleState = "vehicle_state"
    }
}

nonisolated struct TeslaOdometerReading: Equatable {
    let miles: Double
    let date: Date
}

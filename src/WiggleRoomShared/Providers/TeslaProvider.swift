//
//  TeslaProvider.swift
//  WiggleRoom
//

import Foundation

enum TeslaProviderError: Error, Equatable {
    /// No token on the connection.
    case notConnected
    /// Tesla is read-only in this app; a correction is logged as an ordinary
    /// reading via `TrackerStore.logReading` instead.
    case manualLoggingNotSupported
}

/// The Tesla source provider: the odometer of one vehicle, for Mileage
/// trackers, read through the MyTeslaMate Fleet API proxy.
///
/// Like Starling, the connection is a single token the owner pastes in, kept
/// on `ConnectedSource.credentialToken` and synced through their private
/// CloudKit database. A target is a vehicle, identified by its VIN.
@MainActor
final class TeslaProvider: SourceProvider {
    nonisolated let providerId = "tesla"
    nonisolated let displayName = "Tesla"
    nonisolated let requiresConnection = true
    nonisolated let supportedTrackerTypes: Set<TrackerType> = [.mileage]
    nonisolated let targetLabel = "Vehicle"

    private let boundConnection: ConnectedSource?
    private let session: URLSession
    private let now: () -> Date

    /// Odometer reads from the last minute, by VIN, so two trackers on one
    /// car cost one paid request per refresh rather than two.
    private static var recentReadings: [String: (reading: TeslaOdometerReading, fetchedAt: Date)] = [:]
    private static let readingCacheLifetime: TimeInterval = 60

    /// Cleared the first time the proxy turns out not to serve
    /// `vehicle_data_cached`, so later reads in this process go straight to
    /// the live read instead of paying for a request that can only fail.
    private static var proxyServesCachedData = true

    init(connection: ConnectedSource? = nil, session: URLSession = .shared, now: @escaping () -> Date = { .now }) {
        self.boundConnection = connection
        self.session = session
        self.now = now
    }

    func listAvailableTargets(for connection: ConnectedSource) async throws -> [SourceTarget] {
        let vehicles = try await makeClient(for: connection).fetchVehicles()
        return vehicles.map { vehicle in
            let name = vehicle.displayName?.trimmingCharacters(in: .whitespaces) ?? ""
            return SourceTarget(id: vehicle.vin, displayName: name.isEmpty ? "Tesla \u{2026}\(vehicle.vin.suffix(4))" : name)
        }
    }

    func fetchCurrentValue(target: SourceTarget) async throws -> Decimal {
        try await fetchCurrentReading(target: target).value
    }

    /// Converted to the tracker's unit (`SourceTarget.unit`) and rounded at
    /// its precision. Tesla reports miles; a kilometre tracker gets
    /// kilometres. Dated by the vehicle's own timestamp, so a reading taken
    /// while the car slept lands on the chart when it was true.
    func fetchCurrentReading(target: SourceTarget) async throws -> SourceReading {
        guard let boundConnection else { throw TeslaProviderError.notConnected }
        let odometer: TeslaOdometerReading
        if let cached = Self.recentReadings[target.id], now().timeIntervalSince(cached.fetchedAt) < Self.readingCacheLifetime {
            odometer = cached.reading
        } else {
            let result = try await makeClient(for: boundConnection)
                .fetchOdometer(vin: target.id, preferCached: Self.proxyServesCachedData)
            if !result.usedCached { Self.proxyServesCachedData = false }
            odometer = result.reading
            Self.recentReadings[target.id] = (odometer, now())
        }
        let unit = target.unit.flatMap(TrackerUnit.init(rawValue:)) ?? .miles
        return SourceReading(value: Self.convert(miles: odometer.miles, to: unit), date: odometer.date)
    }

    func logManualReading(target: SourceTarget, value: Decimal, date: Date) async throws {
        throw TeslaProviderError.manualLoggingNotSupported
    }

    static func convert(miles: Double, to unit: TrackerUnit) -> Decimal {
        let value = Decimal(miles)
        let converted = unit == .kilometres ? value * Decimal(string: "1.609344")! : value
        return unit.rounded(converted)
    }

    private func makeClient(for connection: ConnectedSource) throws -> TeslaAPIClient {
        guard let token = connection.credentialToken?.trimmingCharacters(in: .whitespacesAndNewlines), !token.isEmpty else {
            throw TeslaProviderError.notConnected
        }
        return TeslaAPIClient(token: token, session: session)
    }

    /// Test seam: forgets cached reads and what was learned about the proxy.
    static func resetCaches() {
        recentReadings = [:]
        proxyServesCachedData = true
    }
}

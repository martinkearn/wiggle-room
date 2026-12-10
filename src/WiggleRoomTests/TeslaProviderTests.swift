//
//  TeslaProviderTests.swift
//  WiggleRoomTests
//

import XCTest
@testable import WiggleRoom

/// Every value here is synthetic: a fake token and a made-up VIN.
@MainActor
final class TeslaProviderTests: XCTestCase {
    private nonisolated static let vin = "5YJTESTVIN0000001"
    private var vin: String { Self.vin }

    override func setUp() {
        super.setUp()
        TeslaProvider.resetCaches()
    }

    override func tearDown() {
        StubURLProtocol.handler = nil
        TeslaProvider.resetCaches()
        super.tearDown()
    }

    private func connectedSource() -> ConnectedSource {
        ConnectedSource(providerId: "tesla", displayName: "Example Car", credentialToken: "test-proxy-token")
    }

    private func makeProvider(_ connection: ConnectedSource) -> TeslaProvider {
        TeslaProvider(connection: connection, session: StubURLProtocol.makeSession())
    }

    private nonisolated static func respond(_ request: URLRequest, status: Int = 200, json: String) -> (HTTPURLResponse, Data) {
        (HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!, Data(json.utf8))
    }

    private nonisolated static func vehicleDataJSON(odometer: Double, timestampMs: Double) -> String {
        #"{"response":{"vehicle_state":{"odometer":\#(odometer),"timestamp":\#(timestampMs)}}}"#
    }

    private func expectError<E: Error & Equatable>(_ expected: E, _ body: () async throws -> Void) async {
        do {
            try await body()
            XCTFail("expected \(expected)")
        } catch let error as E {
            XCTAssertEqual(error, expected)
        } catch {
            XCTFail("unexpected error: \(error)")
        }
    }

    func testIdentity_backsMileageOnly() {
        let provider = TeslaProvider()
        XCTAssertEqual(provider.providerId, "tesla")
        XCTAssertEqual(provider.supportedTrackerTypes, [.mileage])
        XCTAssertEqual(provider.targetLabel, "Vehicle")
    }

    func testConvert_milesToKilometres_roundedAtUnitPrecision() {
        XCTAssertEqual(TeslaProvider.convert(miles: 1000, to: .miles), TrackerUnit.miles.rounded(1000))
        XCTAssertEqual(TeslaProvider.convert(miles: 1000, to: .kilometres), TrackerUnit.kilometres.rounded(Decimal(string: "1609.344")!))
    }

    func testFetch_readsCachedDataThroughTheProxyAndDatesByVehicleTimestamp() async throws {
        nonisolated(unsafe) var urls: [URL] = []
        StubURLProtocol.handler = { request in
            urls.append(request.url!)
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer test-proxy-token")
            return Self.respond(request, json: Self.vehicleDataJSON(odometer: 12345.4, timestampMs: 1_765_000_000_000))
        }

        let reading = try await makeProvider(connectedSource()).fetchCurrentReading(
            target: SourceTarget(id: vin, displayName: "Car", unit: "mi")
        )

        XCTAssertEqual(urls.map(\.host), ["api.myteslamate.com"])
        XCTAssertEqual(urls.map(\.path), ["/api/1/vehicles/\(vin)/vehicle_data_cached"])
        XCTAssertEqual(reading.value, TrackerUnit.miles.rounded(Decimal(12345.4)))
        XCTAssertEqual(reading.date, Date(timeIntervalSince1970: 1_765_000_000))
    }

    func testFetch_whenProxyLacksCachedPath_fallsBackToVehicleStateAndRemembers() async throws {
        nonisolated(unsafe) var paths: [String] = []
        StubURLProtocol.handler = { request in
            paths.append(request.url!.path)
            if request.url!.path.hasSuffix("vehicle_data_cached") {
                return Self.respond(request, status: 404, json: "{}")
            }
            XCTAssertEqual(URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems,
                           [URLQueryItem(name: "endpoints", value: "vehicle_state")])
            return Self.respond(request, json: Self.vehicleDataJSON(odometer: 500, timestampMs: 1_765_000_000_000))
        }
        let provider = makeProvider(connectedSource())

        _ = try await provider.fetchCurrentReading(target: SourceTarget(id: vin, displayName: "Car"))
        _ = try await provider.fetchCurrentReading(target: SourceTarget(id: "5YJTESTVIN0000002", displayName: "Other"))

        XCTAssertEqual(paths, [
            "/api/1/vehicles/\(vin)/vehicle_data_cached",
            "/api/1/vehicles/\(vin)/vehicle_data",
            "/api/1/vehicles/5YJTESTVIN0000002/vehicle_data",
        ])
    }

    func testFetch_secondTrackerOnSameCarWithinAMinute_reusesTheRead() async throws {
        nonisolated(unsafe) var requests = 0
        StubURLProtocol.handler = { request in
            requests += 1
            return Self.respond(request, json: Self.vehicleDataJSON(odometer: 100, timestampMs: 1_765_000_000_000))
        }
        let provider = makeProvider(connectedSource())

        _ = try await provider.fetchCurrentReading(target: SourceTarget(id: vin, displayName: "Car", unit: "mi"))
        let km = try await provider.fetchCurrentReading(target: SourceTarget(id: vin, displayName: "Car", unit: "km"))

        XCTAssertEqual(requests, 1)
        XCTAssertEqual(km.value, TeslaProvider.convert(miles: 100, to: .kilometres))
    }

    func testFetch_statusCodesMapToFriendlyErrors() async {
        for (status, expected) in [(401, TeslaAPIError.invalidToken), (402, .outOfCredits), (408, .vehicleAsleep)] {
            TeslaProvider.resetCaches()
            StubURLProtocol.handler = { request in Self.respond(request, status: status, json: "{}") }
            await expectError(expected) {
                _ = try await self.makeProvider(self.connectedSource())
                    .fetchCurrentReading(target: SourceTarget(id: self.vin, displayName: "Car"))
            }
        }
    }

    func testFetch_withoutToken_throwsNotConnected() async {
        let source = ConnectedSource(providerId: "tesla", displayName: "Example Car")
        await expectError(TeslaProviderError.notConnected) {
            _ = try await self.makeProvider(source).fetchCurrentReading(target: SourceTarget(id: self.vin, displayName: "Car"))
        }
    }

    func testListTargets_namesEachVehicleAndFallsBackToTheVINEnding() async throws {
        StubURLProtocol.handler = { request in
            XCTAssertEqual(request.url!.path, "/api/1/vehicles")
            return Self.respond(request, json: #"{"response":[{"vin":"\#(Self.vin)","display_name":"Example","state":"asleep"},{"vin":"5YJTESTVIN0000002","display_name":null,"state":"online"}]}"#)
        }
        let source = connectedSource()

        let targets = try await makeProvider(source).listAvailableTargets(for: source)

        XCTAssertEqual(targets.map(\.id), [vin, "5YJTESTVIN0000002"])
        XCTAssertEqual(targets.map(\.displayName), ["Example", "Tesla \u{2026}0002"])
    }
}

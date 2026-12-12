import Foundation
import Network
import PanMusicCore
import XCTest
@testable import PanMusicCloud

final class SMBBonjourDiscoveryTests: XCTestCase {
    func testStreamDeduplicatesSortsAndReflectsRemovals() async {
        let browser = FakeSMBBonjourBrowser()
        let discovery = SMBBonjourDiscovery(browser: browser)

        let stream = await discovery.startBrowsing()
        var iterator = stream.makeAsyncIterator()

        browser.emit([
            DiscoveredSMBServer(name: "TrueNAS", txtRecord: ["model": "TrueNAS"]),
            DiscoveredSMBServer(name: "AlphaNAS"),
            DiscoveredSMBServer(name: "TrueNAS", txtRecord: ["model": "TrueNAS"]),
        ])

        let first = await iterator.next()
        XCTAssertEqual(first?.map(\.name), ["AlphaNAS", "TrueNAS"])
        XCTAssertEqual(browser.startCount, 1)

        // Removal of AlphaNAS updates stream snapshot.
        browser.emit([DiscoveredSMBServer(name: "TrueNAS")])
        let second = await iterator.next()
        XCTAssertEqual(second?.map(\.name), ["TrueNAS"])

        await discovery.stopBrowsing()
        let end = await iterator.next()
        XCTAssertNil(end)
        XCTAssertEqual(browser.stopCount, 1)
    }

    func testResolveUpdatesCacheAndSurvivesMetadataRefresh() async throws {
        let browser = FakeSMBBonjourBrowser()
        browser.setResolveHandler { server in
            var copy = server
            copy.host = "192.168.1.88"
            copy.port = 1445
            return copy
        }
        let discovery = SMBBonjourDiscovery(browser: browser)
        let stream = await discovery.startBrowsing()
        var iterator = stream.makeAsyncIterator()

        let raw = DiscoveredSMBServer(name: "Synology", txtRecord: ["model": "DS923+"])
        browser.emit([raw])
        _ = await iterator.next()

        let resolved = try await discovery.resolve(raw)
        XCTAssertEqual(resolved.host, "192.168.1.88")
        XCTAssertEqual(resolved.port, 1445)
        XCTAssertEqual(resolved.suggestedURL?.absoluteString, "smb://192.168.1.88:1445")

        let config = try XCTUnwrap(resolved.configuration(shareName: "Music", username: "nas"))
        XCTAssertEqual(config.host, "192.168.1.88")
        XCTAssertEqual(config.port, 1445)
        XCTAssertEqual(config.shareName, "Music")

        // Next Bonjour refresh without host must preserve the previously resolved host & port.
        let afterResolve = await iterator.next()
        XCTAssertEqual(afterResolve?.first?.host, "192.168.1.88")

        browser.emit([DiscoveredSMBServer(name: "Synology", txtRecord: ["model": "DS923+"])])
        let afterRefresh = await iterator.next()
        XCTAssertEqual(afterRefresh?.first?.host, "192.168.1.88")
        XCTAssertEqual(afterRefresh?.first?.port, 1445)

        await discovery.stopBrowsing()
    }

    func testDiscoverTimeoutReturnsObservedServersAndStopsBrowser() async {
        let browser = FakeSMBBonjourBrowser()
        let discovery = SMBBonjourDiscovery(browser: browser)

        Task {
            try? await Task.sleep(for: .milliseconds(25))
            browser.emit([
                DiscoveredSMBServer(name: "Mac-Studio", host: "192.168.1.12", port: 445),
            ])
        }

        let found = await discovery.discover(timeout: .milliseconds(120))
        XCTAssertEqual(found.map(\.name), ["Mac-Studio"])
        XCTAssertEqual(found.first?.suggestedURL?.absoluteString, "smb://192.168.1.12")
        XCTAssertEqual(browser.stopCount, 1)
    }

    func testBrowserErrorIsRecorded() async {
        let browser = FakeSMBBonjourBrowser()
        let discovery = SMBBonjourDiscovery(browser: browser)
        _ = await discovery.startBrowsing()

        browser.emitError(CloudProviderError.network(description: "Local network permission denied"))
        var errorMessage: String?
        for _ in 0..<25 where errorMessage == nil {
            try? await Task.sleep(for: .milliseconds(20))
            errorMessage = await discovery.lastError()
        }

        XCTAssertNotNil(errorMessage)
        XCTAssertTrue(errorMessage?.contains("Local network permission denied") ?? false)

        await discovery.stopBrowsing()
    }

    func testEndpointParsingStripsIPv6Scope() throws {
        XCTAssertEqual(NWSMBBonjourBrowser.stripInterfaceScope("fe80::1%en0"), "fe80::1")
        XCTAssertEqual(NWSMBBonjourBrowser.stripInterfaceScope("192.168.1.5"), "192.168.1.5")

        let port = try XCTUnwrap(NWEndpoint.Port(rawValue: 445))
        let ipv4Endpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: port)
        let parsed = try XCTUnwrap(NWSMBBonjourBrowser.extractHostPort(from: ipv4Endpoint))
        XCTAssertEqual(parsed.host, "127.0.0.1")
        XCTAssertEqual(parsed.port, 445)
    }
}

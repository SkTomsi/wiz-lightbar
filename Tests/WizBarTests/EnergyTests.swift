import XCTest
import Combine
import AppKit
@testable import WizBar

final class EnergyTests: XCTestCase {
    func testHiddenAppDoesNotSchedulePolling() async {
        await MainActor.run {
            let suite = "LightbarEnergyTests-\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: suite)!
            defer { defaults.removePersistentDomain(forName: suite) }
            let lights = Lights(defaults: defaults)
            defer { lights.shutdown() }
            XCTAssertFalse(lights.isPolling, "A hidden menu bar app must not keep a repeating network timer alive")
        }
    }

    func testKnownBulbHeartbeatDoesNotWritePreferences() async {
        await MainActor.run {
            let suite = "LightbarEnergyTests-\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: suite)!
            defer { defaults.removePersistentDomain(forName: suite) }
            let saved = Data("[{\"ip\":\"192.168.1.42\",\"name\":\"Desk Light\"}]".utf8)
            defaults.set(saved, forKey: "bulbs")
            let lights = Lights(preview: true, defaults: defaults)
            for _ in 0..<20 {
                lights.receivePilot(["state": true, "dimming": 72, "temp": 2700], from: "192.168.1.42")
            }
            XCTAssertEqual(defaults.data(forKey: "bulbs"), saved, "Status replies must not rewrite saved preferences")
        }
    }
    func testPollingFollowsPanelVisibilityAndClosePaths() async throws {
        await MainActor.run {
            _ = NSApplication.shared
            let suite = "LightbarEnergyTests-\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: suite)!
            defer { defaults.removePersistentDomain(forName: suite) }
            defaults.set(Data("[{\"ip\":\"192.168.1.42\",\"name\":\"Desk\"}]".utf8), forKey: "bulbs")
            let lights = Lights(defaults: defaults)
            defer { lights.shutdown() }
            let panel = GlassPanel(contentRect: NSRect(x: 100, y: 100, width: 200, height: 200),
                                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.onHide = { lights.setPanelVisible(false) }
            XCTAssertFalse(lights.isPolling)
            panel.orderFront(nil)
            lights.setPanelVisible(true)
            XCTAssertTrue(lights.isPolling)
            panel.cancelOperation(nil)
            XCTAssertFalse(lights.isPolling, "Escape must stop polling")
            XCTAssertFalse(lights.scanning)
            panel.orderFront(nil)
            lights.setPanelVisible(true)
            XCTAssertTrue(lights.isPolling, "Reopening must resume live status")
            dismissForOutsideClick(panel: panel, at: NSPoint(x: 700, y: 600), statusItemFrame: nil)
            XCTAssertFalse(lights.isPolling, "Outside click must stop polling")
        }
    }

    func testEachPilotReplyPublishesOneBulbUpdate() async {
        await MainActor.run {
            let lights = Lights(preview: true)
            var updates = 0
            let subscription = lights.$bulbs.dropFirst().sink { _ in updates += 1 }
            lights.receivePilot(["state": false, "dimming": 45, "temp": 4000, "sceneId": 15], from: "192.168.1.42")
            XCTAssertEqual(updates, 1)
            XCTAssertEqual(lights.current?.brightness, 45)
            XCTAssertEqual(lights.current?.sceneID, 15)
            withExtendedLifetime(subscription) {}
        }
    }

    func testDiscoveryPersistsIdentityWithoutLiveState() async throws {
        try await MainActor.run {
            let suite = "LightbarEnergyTests-\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: suite)!
            defer { defaults.removePersistentDomain(forName: suite) }
            let lights = Lights(preview: true, defaults: defaults)
            lights.receivePilot(["state": true, "dimming": 72], from: "192.168.1.43")
            let saved = try XCTUnwrap(defaults.data(forKey: "bulbs"))
            let entries = try XCTUnwrap(JSONSerialization.jsonObject(with: saved) as? [[String: Any]])
            XCTAssertTrue(entries.allSatisfy { Set($0.keys) == Set(["ip", "name"]) })
            XCTAssertEqual(entries.count, 2)
            lights.receivePilot(["state": false, "dimming": 20], from: "192.168.1.43")
            XCTAssertEqual(defaults.data(forKey: "bulbs"), saved)
        }
    }

    func testOldPreferencesStillLoad() async throws {
        try await MainActor.run {
            let suite = "LightbarEnergyTests-\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: suite)!
            defer { defaults.removePersistentDomain(forName: suite) }
            let legacy = Bulb(ip: "192.168.1.42", name: "Desk", on: true, brightness: 45, temperature: 4000, lastSeen: Date())
            defaults.set(try JSONEncoder().encode([legacy]), forKey: "bulbs")
            let lights = Lights(defaults: defaults)
            defer { lights.shutdown() }
            XCTAssertEqual(lights.current?.name, "Desk")
            XCTAssertEqual(lights.current?.ip, "192.168.1.42")
            XCTAssertFalse(lights.current?.online ?? true, "Old live status must not be restored as current")
        }
    }

}

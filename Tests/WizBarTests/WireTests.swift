import XCTest
@testable import WizBar

final class WireTests: XCTestCase {
    func testManualAddressValidation() {
        XCTAssertTrue(Wire.validIP("192.168.1.42"))
        for invalid in ["", "light.local", "256.1.1.1", "0.0.0.0", "255.255.255.255", "192.168.1.255"] {
            XCTAssertFalse(Wire.validIP(invalid), invalid)
        }
    }
    func testPilotWireFormat() throws {
        let data = try Wire.packet("setPilot", ["state": true, "dimming": 42, "temp": 2700])
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(object["method"] as? String, "setPilot")
        let params = try XCTUnwrap(object["params"] as? [String: Any])
        XCTAssertEqual(params["state"] as? Bool, true)
        XCTAssertEqual(params["dimming"] as? Int, 42)
        XCTAssertEqual(params["temp"] as? Int, 2700)
        XCTAssertNil(object["hmac"])
    }

    func testSignedPilotWireFormat() throws {
        let data = try Wire.packet("setPilot", ["state": true], signingKey: "00112233445566778899aabbccddeeff")
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(object["method"] as? String, "setPilot")
        XCTAssertEqual(object["env"] as? String, "pro")
        let params = try XCTUnwrap(object["params"] as? [String: Any])
        XCTAssertEqual(params["state"] as? Bool, true)
        XCTAssertNotNil(params["sigTs"])
        let hmac = try XCTUnwrap(object["hmac"] as? String)
        XCTAssertFalse(hmac.isEmpty)
    }
    func testSavedBulbsRoundTrip() throws {
        let bulb = Bulb(ip: "192.168.1.42", name: "Desk")
        let saved = try JSONDecoder().decode([Bulb].self, from: JSONEncoder().encode([bulb]))
        XCTAssertEqual(saved.first?.name, "Desk")
        XCTAssertEqual(saved.first?.id, bulb.ip)
        XCTAssertFalse(try XCTUnwrap(saved.first).online)
    }
}

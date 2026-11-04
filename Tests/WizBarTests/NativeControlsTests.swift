import XCTest
import AppKit
@testable import WizBar

final class NativeControlsTests: XCTestCase {
    func testMenuIconMouseDownDoesNotDismissBeforeToggle() async {
        await MainActor.run {
            _ = NSApplication.shared
            let panel = GlassPanel(contentRect: NSRect(x: 100, y: 100, width: 200, height: 200),
                                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            defer { panel.orderOut(nil) }
            let icon = NSRect(x: 500, y: 800, width: 24, height: 24)
            panel.orderFront(nil)
            XCTAssertTrue(panel.isVisible)
            dismissForOutsideClick(panel: panel, at: NSPoint(x: 512, y: 812), statusItemFrame: icon)
            XCTAssertTrue(panel.isVisible, "The icon action must still see an open panel so it closes rather than reopens it")
            panel.orderOut(nil)
            XCTAssertFalse(panel.isVisible)
            panel.orderFront(nil)
            dismissForOutsideClick(panel: panel, at: NSPoint(x: 700, y: 600), statusItemFrame: icon)
            XCTAssertFalse(panel.isVisible, "Clicks outside the icon should still dismiss")
        }
    }

    func testGlassHasTransparentSpaceOutsideItsEdge() async {
        await MainActor.run {
            let surface = GlassSurface(lights: Lights(preview: true))
            surface.layoutSubtreeIfNeeded()
            XCTAssertEqual(surface.glass.frame.minX, 16, accuracy: 0.1)
            XCTAssertEqual(surface.glass.frame.minY, 16, accuracy: 0.1)
            XCTAssertEqual(surface.bounds.maxX - surface.glass.frame.maxX, 16, accuracy: 0.1)
            XCTAssertEqual(surface.bounds.maxY - surface.glass.frame.maxY, 16, accuracy: 0.1)
            XCTAssertEqual(surface.glass.frame.width, 324, accuracy: 0.1)
        }
    }

    func testGlassPanelHostsTwoNativeSliders() async throws {
        await MainActor.run {
            _ = NSApplication.shared
            let glass = makeGlassContent(lights: Lights(preview: true))
            let window = GlassPanel(contentRect: NSRect(x: 0, y: 0, width: 324, height: 650),
                                    styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            window.isOpaque = false
            window.backgroundColor = .clear
            window.contentView = glass
            glass.layoutSubtreeIfNeeded()
            @MainActor func sliders(in view: NSView) -> [NSSlider] {
                if let slider = view as? NSSlider { return [slider] }
                return view.subviews.flatMap { sliders(in: $0) }
            }
            let controls = sliders(in: glass)
            XCTAssertNotNil(glass.contentView)
            XCTAssertEqual(glass.style, .regular)
            XCTAssertEqual(controls.count, 2)
            XCTAssertEqual(controls.map(\.minValue).sorted(), [10, 2200])
            XCTAssertTrue(controls.allSatisfy { $0.numberOfTickMarks == 0 && $0.sliderType == .linear })
            XCTAssertEqual(glass.contentView!.fittingSize.width, 324, accuracy: 1)
            XCTAssertGreaterThan(glass.contentView!.fittingSize.height, 400)
            XCTAssertLessThan(glass.contentView!.fittingSize.height, 800)
        }
    }
}

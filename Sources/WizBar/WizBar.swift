import SwiftUI
import AppKit
import Combine
import CryptoKit
import Darwin

struct Bulb: Identifiable, Codable {
    var id: String { ip }
    var ip: String
    var name: String
    var on = false
    var brightness = 100.0
    var temperature = 2700.0
    var sceneID: Int?
    var lastSeen: Date?
    var online: Bool { lastSeen.map { Date().timeIntervalSince($0) < 35 } ?? false }
}

enum Wire {
    static func validIP(_ ip: String) -> Bool {
        var address = in_addr()
        return inet_pton(AF_INET, ip, &address) == 1 && ip != "0.0.0.0" && ip != "255.255.255.255" && !ip.hasSuffix(".255")
    }
    static func packet(_ method: String, _ params: [String: Any] = [:], signingKey: String? = nil) throws -> Data {
        var body: [String: Any] = ["method": method, "params": params]
        if let signingKey, let key = Data(hex: signingKey), !key.isEmpty {
            var signedParams = params
            signedParams["sigTs"] = Int(Date().timeIntervalSince1970)
            let paramsData = try JSONSerialization.data(withJSONObject: signedParams, options: [.sortedKeys, .withoutEscapingSlashes])
            let mac = Data(HMAC<SHA256>.authenticationCode(for: paramsData, using: SymmetricKey(data: key)))
            body = ["method": method, "env": "pro", "params": signedParams, "hmac": mac.base64EncodedString()]
        }
        return try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys, .withoutEscapingSlashes])
    }
}

private extension Data {
    init?(hex: String) {
        let chars = Array(hex.trimmingCharacters(in: .whitespacesAndNewlines))
        guard chars.count % 2 == 0 else { return nil }
        var data = Data(capacity: chars.count / 2)
        var index = 0
        while index < chars.count {
            guard let hi = UInt8(String(chars[index..<index+1]), radix: 16),
                  let lo = UInt8(String(chars[index+1..<index+2]), radix: 16) else { return nil }
            data.append((hi << 4) | lo)
            index += 2
        }
        self = data
    }
}

struct SavedLight: Codable {
    var ip: String
    var name: String
}

@MainActor final class Lights: ObservableObject {
    @Published var bulbs: [Bulb] = []
    @Published var selected: String?
    @Published var message: String?
    @Published var scanning = false
    @Published var signingKey: String = ""
    private let defaults: UserDefaults
    private var socketFD: Int32 = -1
    private var reader: DispatchSourceRead?
    private var poller: Timer?
    private var scanTask: Task<Void, Never>?
    private var refreshTask: Task<Void, Never>?
    private var panelVisible = false
    private var hasDiscovered = false
    var current: Bulb? { bulbs.first { $0.ip == selected } }

    var isPolling: Bool { poller?.isValid == true }

    init(preview: Bool = false, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if preview {
            bulbs = [Bulb(ip: "192.168.1.42", name: "Desk Light", on: true, brightness: 72, temperature: 2700, sceneID: 6, lastSeen: Date())]
            selected = bulbs.first?.ip
            signingKey = ""
            return
        }
        if let data = defaults.data(forKey: "bulbs"), let saved = try? JSONDecoder().decode([SavedLight].self, from: data) {
            bulbs = saved.map { Bulb(ip: $0.ip, name: $0.name) }
        }
        signingKey = defaults.string(forKey: "signingKey") ?? ""
        selected = bulbs.first?.ip
        socketFD = Darwin.socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard socketFD >= 0 else { message = "Could not open the local network connection."; return }
        var yes: Int32 = 1
        setsockopt(socketFD, SOL_SOCKET, SO_BROADCAST, &yes, socklen_t(MemoryLayout.size(ofValue: yes)))
        guard fcntl(socketFD, F_SETFL, O_NONBLOCK) == 0 else {
            Darwin.close(socketFD); socketFD = -1
            message = "Could not configure the local network connection."
            return
        }
        var local = sockaddr_in()
        local.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        local.sin_family = sa_family_t(AF_INET)
        let bound = withUnsafePointer(to: &local) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(socketFD, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
        guard bound == 0 else { Darwin.close(socketFD); socketFD = -1; message = "Could not listen for bulb replies."; return }
        let source = DispatchSource.makeReadSource(fileDescriptor: socketFD, queue: .main)
        source.setEventHandler { [weak self] in self?.receive() }
        let fd = socketFD
        source.setCancelHandler { Darwin.close(fd) }
        reader = source
        source.resume()
    }

    func setPanelVisible(_ visible: Bool) {
        guard panelVisible != visible else { return }
        panelVisible = visible
        if visible {
            if !hasDiscovered {
                hasDiscovered = true
                discover()
            } else {
                refresh()
            }
        } else {
            scanTask?.cancel()
            scanTask = nil
            if scanning { scanning = false }
        }
        updatePolling()
    }

    private func updatePolling() {
        guard panelVisible, !bulbs.isEmpty, socketFD >= 0 else {
            poller?.invalidate()
            poller = nil
            return
        }
        guard !isPolling else { return }
        let timer = Timer(timeInterval: 10, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.panelVisible else { return }
                self.refresh()
            }
        }
        timer.tolerance = 2
        poller = timer
        RunLoop.main.add(timer, forMode: .default)
    }

    func shutdown() {
        panelVisible = false
        poller?.invalidate()
        poller = nil
        scanTask?.cancel()
        refreshTask?.cancel()
        reader?.cancel()
        reader = nil
        socketFD = -1
    }
    func save() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let saved = bulbs.map { SavedLight(ip: $0.ip, name: $0.name) }
        if let data = try? encoder.encode(saved), data != defaults.data(forKey: "bulbs") {
            defaults.set(data, forKey: "bulbs")
        }
    }
    func saveSigningKey(_ value: String) {
        let key = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard key != signingKey else { return }
        signingKey = key
        if key.isEmpty { defaults.removeObject(forKey: "signingKey") }
        else { defaults.set(key, forKey: "signingKey") }
        message = key.isEmpty ? "Signing key removed." : "Signing key saved."
    }
    func send(_ ip: String, _ method: String, _ params: [String: Any] = [:], signed: Bool = false) {
        let key = signed ? (signingKey.isEmpty ? nil : signingKey) : nil
        guard socketFD >= 0, let data = try? Wire.packet(method, params, signingKey: key) else { return }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = UInt16(38899).bigEndian
        guard inet_pton(AF_INET, ip, &address.sin_addr) == 1 else { return }
        let count = data.withUnsafeBytes { bytes in
            withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { sendto(socketFD, bytes.baseAddress, bytes.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
        }
        if count < 0 { message = "Could not send to \(ip). Check local network access." }
    }
    func discover() {
        guard socketFD >= 0 else { return }
        scanning = true
        message = nil
        refresh()
        send("255.255.255.255", "getPilot")
        var interfaces: UnsafeMutablePointer<ifaddrs>?
        if getifaddrs(&interfaces) == 0 {
            defer { freeifaddrs(interfaces) }
            var cursor = interfaces
            while let item = cursor {
                let info = item.pointee
                if let address = info.ifa_addr, address.pointee.sa_family == AF_INET,
                   (info.ifa_flags & UInt32(IFF_BROADCAST)) != 0, let destination = info.ifa_dstaddr {
                    let target = UnsafeRawPointer(destination).assumingMemoryBound(to: sockaddr_in.self).pointee
                    var ip = target.sin_addr
                    var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                    if inet_ntop(AF_INET, &ip, &buffer, socklen_t(buffer.count)) != nil { send(String(cString: buffer), "getPilot") }
                }
                cursor = info.ifa_next
            }
        }
        scanTask?.cancel()
        scanTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled, let self else { return }
            self.scanning = false
            if !self.bulbs.contains(where: { $0.online }) { self.message = "No bulbs replied. Use the same Wi-Fi, enable WiZ LAN control, or add an IP below." }
        }
    }
    func refresh() { guard socketFD >= 0 else { return }; for bulb in bulbs { send(bulb.ip, "getPilot") }; objectWillChange.send() }
    func add(_ ip: String) {
        let ip = ip.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Wire.validIP(ip) else { message = "Enter a valid bulb IPv4 address."; return }
        if !bulbs.contains(where: { $0.ip == ip }) { bulbs.append(Bulb(ip: ip, name: "WiZ light \(bulbs.count + 1)")) }
        selected = ip
        save()
        updatePolling()
        send(ip, "getPilot")
    }
    func remove() { bulbs.removeAll { $0.ip == selected }; selected = bulbs.first?.ip; save(); updatePolling() }
    func rename(_ name: String) {
        guard let i = bulbs.firstIndex(where: { $0.ip == selected }) else { return }
        bulbs[i].name = name.isEmpty ? "WiZ light" : name
        save()
    }
    func control(_ params: [String: Any], all: Bool = false, ips: [String]? = nil) {
        let targets = ips ?? (all ? bulbs.map(\.ip) : selected.map { [$0] } ?? [])
        for ip in targets { send(ip, "setPilot", params, signed: true) }
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled, let self else { return }
            for ip in targets { self.send(ip, "getPilot") }
        }
    }
    private func receive() {
        while true {
            var buffer = [UInt8](repeating: 0, count: 8192)
            var peer = sockaddr_in()
            var size = socklen_t(MemoryLayout<sockaddr_in>.size)
            let count = withUnsafeMutablePointer(to: &peer) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { recvfrom(socketFD, &buffer, buffer.count, 0, $0, &size) } }
            guard count > 0 else { break }
            guard peer.sin_port == UInt16(38899).bigEndian,
                  let json = try? JSONSerialization.jsonObject(with: Data(buffer.prefix(count))) as? [String: Any],
                  let method = json["method"] as? String else { continue }
            var address = peer.sin_addr
            var chars = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            inet_ntop(AF_INET, &address, &chars, socklen_t(chars.count))
            let ip = String(cString: chars)
            if let error = json["error"] as? [String: Any] {
                let code = (error["code"] as? NSNumber)?.intValue
                if method == "setPilot", (code == -32602 || code == -32605) {
                    message = signingKey.isEmpty
                        ? "This bulb needs a WiZ signing key. Use More -> Set Signing Key (WiZ app export)."
                        : "Bulb rejected the signed command. Check the WiZ signing key."
                } else {
                    message = "\(ip) rejected the command. This bulb may not support it."
                }
                continue
            }
            guard ["getPilot", "syncPilot", "setPilot"].contains(method) else { continue }
            if let pilot = (json["result"] ?? json["params"]) as? [String: Any], let _ = pilot["state"] as? Bool {
                receivePilot(pilot, from: ip)
            } else if method == "setPilot" {
                message = nil
            }
        }
    }

    func receivePilot(_ pilot: [String: Any], from ip: String) {
        guard let on = pilot["state"] as? Bool else { return }
        let index = bulbs.firstIndex(where: { $0.ip == ip })
        var updated = index.map { bulbs[$0] } ?? Bulb(ip: ip, name: "WiZ light \(bulbs.count + 1)")
        updated.on = on
        updated.lastSeen = Date()
        if let dim = (pilot["dimming"] as? NSNumber)?.doubleValue { updated.brightness = dim }
        if let temp = (pilot["temp"] as? NSNumber)?.doubleValue { updated.temperature = temp }
        updated.sceneID = pilot["sceneId"] as? Int
        // Publish one complete snapshot per reply, not one mutation per field.
        if let index {
            bulbs[index] = updated
        } else {
            bulbs.append(updated)
            save()
            updatePolling()
        }
        if selected == nil { selected = ip }
        if message != nil { message = nil }
    }
}

@main struct WizBarApp: App {
    @NSApplicationDelegateAdaptor(MenuBarDelegate.self) private var delegate
    var body: some Scene { Settings { EmptyView() } }
}

final class GlassPanel: NSPanel {
    var onHide: (() -> Void)?
    override func orderOut(_ sender: Any?) {
        let wasVisible = isVisible
        super.orderOut(sender)
        if wasVisible { onHide?() }
    }
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) { orderOut(sender) }
}

@MainActor final class MenuBarDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var panel: GlassPanel!
    private var lights: Lights!
    private var mcp: MCPServer!
    private var outsideMonitor: Any?
    private var sizeUpdates: AnyCancellable?
    private var sleepEvents: AnyCancellable?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        lights = Lights()
        mcp = MCPServer(lights: lights)
        mcp.start()
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            button.image = NSImage(systemSymbolName: "lightbulb", accessibilityDescription: "Lightbar")
            button.target = self
            button.action = #selector(togglePanel)
        }
        let surface = GlassSurface(lights: lights, mcp: mcp)
        let size = surface.preferredSize
        panel = GlassPanel(contentRect: NSRect(origin: .zero, size: size),
                           styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .popUpMenu
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = surface
        panel.onHide = { [weak self] in self?.stopPanelActivity() }
        let workspace = NSWorkspace.shared.notificationCenter
        sleepEvents = Publishers.Merge(
            workspace.publisher(for: NSWorkspace.willSleepNotification),
            workspace.publisher(for: NSWorkspace.screensDidSleepNotification)
        )
        .receive(on: RunLoop.main)
        .sink { [weak self] _ in self?.panel.orderOut(nil) }
    }

    private func startPanelActivity() {
        lights.setPanelVisible(true)
        outsideMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            guard let self, self.panel.isVisible else { return }
            dismissForOutsideClick(panel: self.panel, at: NSEvent.mouseLocation, statusItemFrame: self.statusItemScreenFrame)
        }
        sizeUpdates = lights.objectWillChange
            .debounce(for: .milliseconds(50), scheduler: RunLoop.main)
            .sink { [weak self] in self?.resizePanel() }
    }

    private func stopPanelActivity() {
        lights.setPanelVisible(false)
        if let outsideMonitor { NSEvent.removeMonitor(outsideMonitor) }
        outsideMonitor = nil
        sizeUpdates?.cancel()
        sizeUpdates = nil
    }

    private var statusItemScreenFrame: NSRect? {
        guard let button = statusItem.button, let window = button.window else { return nil }
        return window.convertToScreen(button.convert(button.bounds, to: nil))
    }

    @objc private func togglePanel() {
        guard !panel.isVisible else { panel.orderOut(nil); return }
        guard let button = statusItem.button, let window = button.window else { return }
        let anchor = window.convertToScreen(button.convert(button.bounds, to: nil))
        let size = (panel.contentView as? GlassSurface)?.preferredSize ?? panel.frame.size
        let visible = window.screen?.visibleFrame ?? NSScreen.main!.visibleFrame
        panel.setContentSize(NSSize(width: size.width, height: min(size.height, visible.height - 16)))
        let x = min(max(anchor.midX - panel.frame.width / 2, visible.minX + 8), visible.maxX - panel.frame.width - 8)
        panel.setFrameOrigin(NSPoint(x: x, y: anchor.minY - panel.frame.height + GlassSurface.inset - 6))
        panel.makeKeyAndOrderFront(nil)
        startPanelActivity()
    }

    private func resizePanel() {
        guard panel.isVisible, let surface = panel.contentView as? GlassSurface else { return }
        surface.glass.contentView?.layoutSubtreeIfNeeded()
        let size = surface.preferredSize
        let screen = panel.screen?.visibleFrame ?? NSScreen.main!.visibleFrame
        let height = min(size.height, screen.height - 16)
        let top = panel.frame.maxY
        panel.setFrame(NSRect(x: panel.frame.minX, y: top - height, width: size.width, height: height), display: true)
    }

    func applicationWillTerminate(_ notification: Notification) {
        stopPanelActivity()
        sleepEvents?.cancel()
        mcp.stop()
        lights.shutdown()
    }
}

/// Menu bar mouse-down can reach the global monitor before the button's
/// mouse-up action. Keep the panel visible until that action toggles it closed.
@MainActor func dismissForOutsideClick(panel: NSPanel, at point: NSPoint, statusItemFrame: NSRect?) {
    if let statusItemFrame, statusItemFrame.contains(point) { return }
    panel.orderOut(nil)
}

/// Leave room for the glass compositor's curved edge and shadow. Making the
/// glass itself the window content view clips those effects to the window rect.
@MainActor final class GlassSurface: NSView {
    static let inset: CGFloat = 16
    let glass: NSGlassEffectView
    var preferredSize: NSSize {
        let size = glass.contentView?.fittingSize ?? NSSize(width: 324, height: 600)
        return NSSize(width: size.width + Self.inset * 2, height: size.height + Self.inset * 2)
    }
    init(lights: Lights, mcp: MCPServer? = nil) {
        glass = makeGlassContent(lights: lights, mcp: mcp)
        super.init(frame: .zero)
        addSubview(glass)
        setFrameSize(preferredSize)
        glass.frame = bounds.insetBy(dx: Self.inset, dy: Self.inset)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func layout() {
        super.layout()
        glass.frame = bounds.insetBy(dx: Self.inset, dy: Self.inset)
    }
}

@MainActor func makeGlassContent(lights: Lights, mcp: MCPServer? = nil) -> NSGlassEffectView {
    let host = NSHostingView(rootView: Panel(lights: lights, mcp: mcp))
    host.sizingOptions = [.intrinsicContentSize]
    let glass = NSGlassEffectView()
    glass.style = .regular
    glass.cornerRadius = 24
    #if compiler(>=6.4)
    if #available(macOS 27.0, *) { glass.effectIsInteractive = true }
    #endif
    glass.contentView = host
    host.frame = NSRect(origin: .zero, size: host.fittingSize)
    host.autoresizingMask = [.width, .height]
    glass.frame = host.frame
    return glass
}

/// The platform slider draws its own track and knob and handles native keyboard,
/// accessibility and mouse tracking; no custom slider drawing is involved.
struct MacSlider: NSViewRepresentable {
    @Binding var value: Double
    var range: ClosedRange<Double>
    var label: String
    var onEditingChanged: (Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> TrackingSlider {
        let slider = TrackingSlider(value: value, minValue: range.lowerBound, maxValue: range.upperBound,
                                    target: context.coordinator, action: #selector(Coordinator.changed(_:)))
        slider.sliderType = .linear
        slider.controlSize = .large
        slider.numberOfTickMarks = 0
        slider.isContinuous = true
        slider.setAccessibilityLabel(label)
        slider.editingChanged = { [weak coordinator = context.coordinator] editing in
            coordinator?.parent.onEditingChanged(editing)
        }
        return slider
    }
    func updateNSView(_ slider: TrackingSlider, context: Context) {
        context.coordinator.parent = self
        if !slider.trackingMouse { slider.doubleValue = value }
    }
    final class Coordinator: NSObject {
        var parent: MacSlider
        init(_ parent: MacSlider) { self.parent = parent }
        @objc func changed(_ sender: TrackingSlider) {
            parent.value = sender.doubleValue
            if !sender.trackingMouse { parent.onEditingChanged(false) }
        }
    }
}

final class TrackingSlider: NSSlider {
    var trackingMouse = false
    var editingChanged: ((Bool) -> Void)?
    override func mouseDown(with event: NSEvent) {
        trackingMouse = true
        editingChanged?(true)
        super.mouseDown(with: event)
        trackingMouse = false
        editingChanged?(false)
    }
}

@MainActor final class ColorPanelController: NSObject, ObservableObject {
    private var onChange: ((NSColor) -> Void)?
    private var pending: Task<Void, Never>?

    func show(color: NSColor, onChange: @escaping (NSColor) -> Void) {
        self.onChange = onChange
        let panel = NSColorPanel.shared
        panel.showsAlpha = false
        panel.color = color
        panel.isContinuous = true
        panel.setTarget(self)
        panel.setAction(#selector(colorChanged(_:)))
        // The menu bar utility is an accessory app; explicitly activate it before
        // presenting the shared panel so the panel can become key and stay open.
        NSApplication.shared.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        panel.orderFrontRegardless()
    }

    @objc private func colorChanged(_ sender: NSColorPanel) {
        guard let color = sender.color.usingColorSpace(.sRGB) else { return }
        pending?.cancel()
        let callback = onChange
        pending = Task {
            try? await Task.sleep(for: .milliseconds(100))
            guard !Task.isCancelled else { return }
            callback?(color)
        }
    }

    func dismiss() {
        pending?.cancel()
        onChange = nil
        NSColorPanel.shared.orderOut(nil)
    }
}

struct LightPreset: Identifiable {
    let id: Int
    let name: String
    let symbol: String
    let tint: Color

    static let all: [LightPreset] = [
        .init(id: 6, name: "Cozy", symbol: "lamp.table.fill", tint: .orange),
        .init(id: 15, name: "Focus", symbol: "sun.max.fill", tint: .blue),
        .init(id: 14, name: "Night", symbol: "moon.fill", tint: .indigo),
        .init(id: 3, name: "Sunset", symbol: "sunset.fill", tint: .orange),
        .init(id: 5, name: "Fireplace", symbol: "flame.fill", tint: .red),
        .init(id: 1, name: "Ocean", symbol: "water.waves", tint: .cyan),
        .init(id: 2, name: "Romance", symbol: "heart.fill", tint: .pink),
        .init(id: 7, name: "Forest", symbol: "leaf.fill", tint: .green),
        .init(id: 4, name: "Party", symbol: "party.popper.fill", tint: .purple),
        .init(id: 16, name: "Relax", symbol: "cup.and.saucer.fill", tint: .teal),
        .init(id: 18, name: "TV", symbol: "tv.fill", tint: .indigo),
        .init(id: 29, name: "Candle", symbol: "flame", tint: .orange)
    ]
}

struct ControlTile<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        content.padding(12).frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct Panel: View {
    @ObservedObject var lights: Lights
    @ObservedObject var mcp: MCPServer
    @StateObject private var colors = ColorPanelController()
    @State private var ip = ""
    @State private var editingMCPPort = false
    @State private var mcpPortDraft = ""

    init(lights: Lights, mcp: MCPServer? = nil) {
        self.lights = lights
        self.mcp = mcp ?? MCPServer(lights: lights)
    }
    @State private var color = Color.orange
    @State private var brightness = 100.0
    @State private var temperature = 2700.0
    @State private var name = ""
    @State private var editingName = false
    @State private var addingLight = false
    @State private var editingSigningKey = false
    @State private var signingKeyDraft = ""
    @State private var mode = 0
    @State private var editingBrightness = false
    @State private var editingTemperature = false

    var body: some View {
        VStack(spacing: 0) {
            header
            if let bulb = lights.current {
                lightTile(bulb)
                Divider().padding(.horizontal, 12)
                ControlTile {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("Brightness").fontWeight(.semibold)
                            Spacer()
                            Text("\(Int(brightness))%").foregroundStyle(.secondary).monospacedDigit()
                        }
                        HStack(spacing: 10) {
                            Image(systemName: "sun.min.fill").foregroundStyle(.secondary)
                            MacSlider(value: $brightness, range: 10...100, label: "Brightness") { editing in
                                editingBrightness = editing
                                if !editing { lights.control(["state": true, "dimming": Int(brightness)]) }
                            }.frame(height: 26)
                            Image(systemName: "sun.max.fill").foregroundStyle(.secondary)
                        }
                        Divider()
                        Picker("Light appearance", selection: $mode) {
                            Text("White").tag(0)
                            Text("Color").tag(1)
                        }.pickerStyle(.segmented).labelsHidden()
                        if mode == 0 {
                            HStack(spacing: 10) {
                                Image(systemName: "sun.haze.fill").foregroundStyle(.orange)
                                MacSlider(value: $temperature, range: 2200...6500, label: "White temperature") { editing in
                                    editingTemperature = editing
                                    if !editing { lights.control(["state": true, "temp": Int((temperature / 100).rounded()) * 100]) }
                                }.frame(height: 26)
                                Image(systemName: "sun.max.fill").foregroundStyle(.blue)
                            }
                            HStack {
                                Text("Warm"); Spacer()
                                Text("\(Int(temperature)) K").monospacedDigit()
                                Spacer(); Text("Cool")
                            }.font(.caption).foregroundStyle(.secondary)
                        } else {
                            HStack(spacing: 0) {
                                ForEach(Array(swatches.enumerated()), id: \.offset) { index, swatch in
                                    Button { applyColor(NSColor(swatch)) } label: {
                                        Circle().fill(swatch).frame(width: 23, height: 23)
                                            .overlay(Circle().strokeBorder(.primary.opacity(0.1)))
                                            .frame(maxWidth: .infinity).frame(height: 30)
                                    }.buttonStyle(.plain).accessibilityLabel(Text(["Red", "Orange", "Yellow", "Green", "Cyan", "Blue", "Purple"][index]))
                                }
                                Button(action: showColors) {
                                    Image(systemName: "slider.horizontal.3").frame(width: 30, height: 30)
                                }.buttonStyle(.borderless).help("More colors…")
                            }
                            Button("More Colors…", action: showColors).buttonStyle(.link).font(.caption)
                        }
                    }
                }
                Divider().padding(.horizontal, 12)
                ControlTile {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("Presets").fontWeight(.semibold)
                            Spacer()
                            if let active = LightPreset.all.first(where: { $0.id == bulb.sceneID }), bulb.on {
                                Text(active.name).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 7), count: 3), spacing: 7) {
                            ForEach(LightPreset.all) { preset in
                                Button { lights.control(["state": true, "sceneId": preset.id]) } label: {
                                    VStack(spacing: 5) {
                                        Image(systemName: preset.symbol).font(.system(size: 18, weight: .medium))
                                            .foregroundStyle(preset.tint)
                                        Text(preset.name).font(.system(size: 11, weight: .medium)).foregroundStyle(.primary)
                                    }.frame(maxWidth: .infinity).frame(height: 52)
                                }
                                .buttonStyle(.glass)
                                .tint(bulb.on && bulb.sceneID == preset.id ? Color.accentColor : nil)
                                .accessibilityLabel(preset.name)
                                .accessibilityAddTraits(bulb.on && bulb.sceneID == preset.id ? .isSelected : [])
                            }
                        }
                    }
                }
                if lights.bulbs.count > 1 {
                    HStack {
                        Text("All Lights").foregroundStyle(.secondary)
                        Spacer()
                        Button("On") { lights.control(["state": true], all: true) }
                        Button("Off") { lights.control(["state": false], all: true) }
                    }.font(.caption).padding(.horizontal, 4)
                }
            } else {
                ControlTile {
                    VStack(spacing: 12) {
                        Image(systemName: "lightbulb.2").font(.system(size: 32, weight: .light)).foregroundStyle(.secondary)
                        Text("No Lights Found").font(.headline)
                        Text("Connect to the same Wi-Fi as your WiZ lights to get started.")
                            .foregroundStyle(.secondary).multilineTextAlignment(.center)
                        Button("Add Light…") { addingLight = true }
                    }.frame(maxWidth: .infinity).padding(.vertical, 18)
                }
            }
            if let message = lights.message {
                Text(message).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4)
            }
        }
        .padding(12).frame(width: 324)

        .onAppear { sync() }
        .onChange(of: lights.selected) { colors.dismiss(); sync() }
        .onChange(of: lights.current?.brightness) { if !editingBrightness { brightness = lights.current?.brightness ?? 100 } }
        .onChange(of: lights.current?.temperature) { if !editingTemperature { temperature = min(6500, max(2200, lights.current?.temperature ?? 2700)) } }
        .alert("Rename Light", isPresented: $editingName) {
            TextField("Name", text: $name)
            Button("Save") { lights.rename(name) }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Add Light", isPresented: $addingLight) {
            TextField("IPv4 address", text: $ip)
            Button("Add") { lights.add(ip); ip = "" }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Enter the light’s IP address from your router or WiZ app.") }
        .alert("WiZ Signing Key", isPresented: $editingSigningKey) {
            TextField("udp_signing_key", text: $signingKeyDraft)
            Button("Save") { lights.saveSigningKey(signingKeyDraft) }
            Button("Remove", role: .destructive) { signingKeyDraft = ""; lights.saveSigningKey("") }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Only needed for newer WiZ firmware that rejects commands. Paste the udp_signing_key from the WiZ app local integration export.") }
        .alert("MCP Port", isPresented: $editingMCPPort) {
            TextField("Port", text: $mcpPortDraft)
            Button("Save") { mcp.setPort(mcpPortDraft) }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Localhost TCP port for the MCP HTTP endpoint (default 8888).") }
    }

    private var header: some View {
        HStack {
            Text("Lightbar").font(.system(size: 13, weight: .semibold))
            Spacer()
            if lights.scanning { ProgressView().controlSize(.mini) }
            Button { lights.discover() } label: { Image(systemName: "arrow.clockwise") }
                .buttonStyle(.borderless).help("Discover lights").disabled(lights.scanning)
            Menu {
                Button("Add Light…") { addingLight = true }
                Button("Set Signing Key…") { signingKeyDraft = lights.signingKey; editingSigningKey = true }
                if let bulb = lights.current {
                    Button("Rename Light…") { name = bulb.name; editingName = true }
                    Button("Forget Light", role: .destructive) { colors.dismiss(); lights.remove() }
                    Text(bulb.ip)
                }
                Divider()
                Button(mcp.running ? "Stop MCP Server" : "Start MCP Server") {
                    if mcp.running { mcp.stop() } else { mcp.start() }
                }
                Button("MCP Port…") { mcpPortDraft = String(mcp.port); editingMCPPort = true }
                if !mcp.status.isEmpty { Text(mcp.status) }
                Divider()
                Button("Quit Lightbar") { NSApplication.shared.terminate(nil) }.keyboardShortcut("q")
            } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("More options")
        }.foregroundStyle(.secondary).padding(.horizontal, 4).padding(.vertical, 3)
    }

    private func lightTile(_ bulb: Bulb) -> some View {
        ControlTile {
            HStack(spacing: 12) {
                Button { lights.control(["state": !bulb.on]) } label: {
                    Image(systemName: bulb.on ? "lightbulb.fill" : "lightbulb")
                        .font(.system(size: 21, weight: .medium))
                        .foregroundStyle(bulb.on ? Color.white : Color.secondary)
                        .frame(width: 42, height: 42)
                        .background(bulb.on ? Color.orange : Color.primary.opacity(0.07), in: Circle())
                }.buttonStyle(.plain).help(bulb.on ? "Turn off" : "Turn on")
                VStack(alignment: .leading, spacing: 3) {
                    if lights.bulbs.count > 1 {
                        Menu {
                            ForEach(lights.bulbs) { light in
                                Button { lights.selected = light.ip } label: {
                                    if light.ip == bulb.ip { Label(light.name, systemImage: "checkmark") }
                                    else { Text(light.name) }
                                }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Text(bulb.name).fontWeight(.semibold).lineLimit(1)
                                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
                            }
                        }.menuStyle(.borderlessButton).fixedSize(horizontal: false, vertical: true)
                    } else { Text(bulb.name).fontWeight(.semibold).lineLimit(1) }
                    Text(bulb.online ? (bulb.on ? "On" : "Off") : "Not responding")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Toggle("Power", isOn: Binding(get: { bulb.on }, set: { lights.control(["state": $0]) }))
                    .toggleStyle(.switch).labelsHidden().controlSize(.small)
            }
        }
    }
    private var swatches: [Color] { [.red, .orange, .yellow, .green, .cyan, .blue, .purple] }
    private func applyColor(_ value: NSColor) {
        guard let rgb = value.usingColorSpace(.sRGB) else { return }
        color = Color(nsColor: rgb)
        lights.control(["state": true, "r": Int((rgb.redComponent * 255).rounded()), "g": Int((rgb.greenComponent * 255).rounded()), "b": Int((rgb.blueComponent * 255).rounded())])
    }
    private func showColors() {
        let target = lights.selected
        colors.show(color: NSColor(color)) { rgb in
            guard lights.selected == target else { return }
            applyColor(rgb)
        }
    }
    private func sync() {
        brightness = lights.current?.brightness ?? 100
        temperature = min(6500, max(2200, lights.current?.temperature ?? 2700))
    }
}

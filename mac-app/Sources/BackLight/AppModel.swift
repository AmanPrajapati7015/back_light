import AppKit
import ServiceManagement
import SwiftUI

@MainActor
final class AppModel: ObservableObject {
    enum Mode: String, CaseIterable {
        case color = "Color"
        case screen = "Screen"
    }

    /// Per-channel gain for Screen mode, from main.py's greenFactor / blueFactor.
    static let screenGain = (r: 1.0, g: 0.25, b: 0.15)

    let led = LEDController()
    private let sampler = ScreenSampler()
    private let defaults = UserDefaults.standard
    private var samplerTask: Task<Void, Never>?
    private var lastScreen: (r: Double, g: Double, b: Double)?

    @Published var mode: Mode {
        didSet { defaults.set(mode.rawValue, forKey: "mode"); applyMode() }
    }
    @Published var hue: Double {
        didSet { defaults.set(hue, forKey: "hue"); sendManual() }
    }
    @Published var saturation: Double {
        didSet { defaults.set(saturation, forKey: "saturation"); sendManual() }
    }
    @Published var brightness: Double {
        didSet { defaults.set(brightness, forKey: "brightness"); mode == .color ? sendManual() : sendScreen() }
    }
    /// 0 means all displays.
    @Published var display: CGDirectDisplayID {
        didSet { defaults.set(Int(display), forKey: "display"); if mode == .screen { restartSampler() } }
    }
    @Published private(set) var screenColor: Color = .black
    @Published private(set) var screenError: String?

    init() {
        defaults.register(defaults: ["mode": Mode.color.rawValue, "hue": 0.05, "saturation": 0.8,
                                     "brightness": 1.0, "display": 0])
        mode = Mode(rawValue: defaults.string(forKey: "mode") ?? "") ?? .color
        hue = defaults.double(forKey: "hue")
        saturation = defaults.double(forKey: "saturation")
        brightness = defaults.double(forKey: "brightness")
        display = CGDirectDisplayID(defaults.integer(forKey: "display"))

        sampler.onColor = { [weak self] r, g, b in
            Task { @MainActor in self?.handleScreen(r, g, b) }
        }
        sampler.onError = { [weak self] error in
            Task { @MainActor in self?.screenError = error.localizedDescription }
        }

        led.connect()
        applyMode()
    }

    // MARK: Displays

    struct DisplayInfo: Identifiable {
        let id: CGDirectDisplayID
        let name: String
    }

    var displays: [DisplayInfo] {
        NSScreen.screens.compactMap { screen in
            guard let n = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
            return DisplayInfo(id: n.uint32Value, name: screen.localizedName)
        }
    }

    // MARK: Launch at login

    var launchAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            objectWillChange.send()
            do {
                if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {
                NSLog("BackLight: launch at login failed: \(error)")
            }
        }
    }

    // MARK: Output

    private func applyMode() {
        restartSampler()
        if mode == .color { sendManual() }
    }

    private func sendManual() {
        guard mode == .color else { return }
        let (r, g, b) = Self.hsv(hue, saturation, brightness)
        led.send(RGB(r: r * 255, g: g * 255, b: b * 255))
    }

    private func handleScreen(_ r: Double, _ g: Double, _ b: Double) {
        guard mode == .screen else { return }
        lastScreen = (r, g, b)
        screenColor = Color(red: r / 255, green: g / 255, blue: b / 255)
        sendScreen()
    }

    private func sendScreen() {
        guard mode == .screen, let c = lastScreen else { return }
        let k = Self.screenGain
        led.send(RGB(r: c.r * k.r * brightness, g: c.g * k.g * brightness, b: c.b * k.b * brightness))
    }

    /// Start/stop/retarget capture. Each call waits for the previous one so streams never overlap.
    private func restartSampler() {
        let previous = samplerTask
        let wantScreen = mode == .screen
        let ids = display == 0 ? displays.map(\.id) : [display]
        samplerTask = Task {
            await previous?.value
            if wantScreen {
                do {
                    try await sampler.start(displayIDs: ids)
                    screenError = nil
                } catch {
                    screenError = CGPreflightScreenCaptureAccess()
                        ? error.localizedDescription
                        : "Allow Screen Recording for BackLight, then reopen it."
                }
            } else {
                await sampler.stop()
                screenError = nil
            }
        }
    }

    static func hsv(_ h: Double, _ s: Double, _ v: Double) -> (Double, Double, Double) {
        let i = Int(h * 6) % 6
        let f = h * 6 - floor(h * 6)
        let p = v * (1 - s), q = v * (1 - f * s), t = v * (1 - (1 - f) * s)
        switch i {
        case 0: return (v, t, p)
        case 1: return (q, v, p)
        case 2: return (p, v, t)
        case 3: return (p, q, v)
        case 4: return (t, p, v)
        default: return (v, p, q)
        }
    }
}

import SwiftUI

@main
struct BackLightApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        MenuBarExtra {
            MenuView(model: model, led: model.led)
        } label: {
            StatusIcon(led: model.led)
        }
        .menuBarExtraStyle(.window)
    }
}

struct StatusIcon: View {
    @ObservedObject var led: LEDController

    var body: some View {
        Image(systemName: led.state == .connected ? "lightbulb.fill" : "lightbulb.slash")
    }
}

struct MenuView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var led: LEDController

    var body: some View {
        VStack(spacing: 14) {
            connectionRow

            Picker("", selection: $model.mode) {
                ForEach(AppModel.Mode.allCases, id: \.self) { Text($0.rawValue) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            if model.mode == .color {
                ColorWheel(hue: $model.hue, saturation: $model.saturation, brightness: model.brightness)
                    .frame(width: 180, height: 180)
            } else {
                screenSection
            }

            HStack(spacing: 8) {
                Image(systemName: "sun.min").foregroundStyle(.secondary)
                Slider(value: $model.brightness, in: 0...1)
                Image(systemName: "sun.max").foregroundStyle(.secondary)
            }

            Divider()

            HStack {
                Toggle("Launch at login", isOn: $model.launchAtLogin)
                    .toggleStyle(.checkbox)
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }
            .controlSize(.small)
        }
        .padding(14)
        .frame(width: 240)
    }

    private var connectionRow: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(led.state == .connected ? Color.green : Color.secondary.opacity(0.5))
                .frame(width: 8, height: 8)
            Text(led.state.label).font(.callout)
            Spacer()
            switch led.state {
            case .connected, .connecting, .scanning:
                Button("Disconnect") { led.disconnect() }
            default:
                Button("Connect") { led.connect() }
            }
        }
        .controlSize(.small)
    }

    private var screenSection: some View {
        VStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 8)
                .fill(model.screenColor)
                .frame(height: 44)
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.quaternary))

            if model.displays.count > 1 {
                Picker("Display", selection: $model.display) {
                    Text("All displays").tag(CGDirectDisplayID(0))
                    ForEach(model.displays) { Text($0.name).tag($0.id) }
                }
                .controlSize(.small)
            }

            if let error = model.screenError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button("Open Screen Recording Settings") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
                }
                .controlSize(.small)
            }
        }
    }
}

import SwiftUI
import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    var engine: AudioEngine?

    // Closing the window quits the app, and the sound goes back to normal
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task { @MainActor in Updater.shared.start() }
    }

    func applicationWillTerminate(_ notification: Notification) {
        engine?.shutdown()
        // A downloaded update replaces the app now; the next launch is the new version
        MainActor.assumeIsolated { Updater.shared.installOnQuit() }
    }
}

@main
struct VolumeBoostApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var engine = AudioEngine()

    var body: some Scene {
        Window("Volume Boost", id: "main") {
            ContentView(engine: engine)
                .onAppear {
                    appDelegate.engine = engine
                    engine.startIfNeeded()
                }
        }
        .windowResizability(.contentSize)
        .commands {
            CommandGroup(after: .appInfo) { UpdateMenu() }
        }
    }
}

/// “Check for Updates…” and the automatic-check switch in the app menu.
struct UpdateMenu: View {
    @ObservedObject private var updater = Updater.shared

    var body: some View {
        Button(updater.menuTitle) { updater.menuAction() }
            .disabled(updater.state == .checking)
        Toggle(Updater.automaticTitle, isOn: $updater.checksAutomatically)
    }
}

struct ContentView: View {
    @ObservedObject var engine: AudioEngine
    @ObservedObject private var updater = Updater.shared
    @State private var showHelp = false
    private let presets: [Double] = [100, 200, 300, 400]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text(Strings.volume)
                    .font(.headline)
                Spacer()
                Text(verbatim: "\(Int(engine.percent))%")
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(engine.percent > 100 ? Color.orange : Color.primary)
            }

            Slider(value: $engine.percent, in: 100...600, step: 10) {
                EmptyView()
            } minimumValueLabel: {
                Text(verbatim: "100%").font(.caption).foregroundStyle(.secondary)
            } maximumValueLabel: {
                Text(verbatim: "600%").font(.caption).foregroundStyle(.secondary)
            }
            .tint(.orange)

            HStack(spacing: 8) {
                ForEach(Array(presets.enumerated()), id: \.offset) { index, value in
                    presetButton(value, index: index)
                }
            }

            Toggle(isOn: $engine.compress) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(Strings.evenOut)
                    Text(Strings.evenOutHint)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .toggleStyle(.switch)
            .tint(.orange)

            Divider()

            HStack(spacing: 6) {
                Circle()
                    .fill(engine.isRunning ? Color.green : Color.red)
                    .frame(width: 8, height: 8)
                Text(engine.status)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                Spacer()
                Button(Strings.noSound) { showHelp.toggle() }
                    .buttonStyle(.link)
                    .font(.caption)
                    .popover(isPresented: $showHelp, arrowEdge: .bottom) {
                        HelpView()
                    }
            }

            Text(Strings.closeHint)
                .font(.caption2)
                .foregroundStyle(.tertiary)

            if updater.hasUpdate {
                HStack(spacing: 6) {
                    if let note = updater.quitNote {
                        Text(note).foregroundStyle(.secondary)
                    }
                    Button(updater.menuTitle) { updater.menuAction() }
                        .buttonStyle(.link)
                }
                .font(.caption2)
            }
        }
        .padding(20)
        .frame(width: 330)
    }

    @ViewBuilder
    private func presetButton(_ value: Double, index: Int) -> some View {
        let button = Button {
            engine.percent = value
        } label: {
            Text(verbatim: "\(Int(value))%").frame(maxWidth: .infinity)
        }
        .keyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: .command)

        if engine.percent == value {
            button.buttonStyle(.borderedProminent).tint(.orange)
        } else {
            button.buttonStyle(.bordered)
        }
    }
}

struct HelpView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(Strings.helpTitle).font(.headline)
            Text(Strings.helpBody)
                .fixedSize(horizontal: false, vertical: true)
            Button(Strings.openSettings) {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AudioCapture") {
                    NSWorkspace.shared.open(url)
                }
            }
        }
        .font(.callout)
        .padding(16)
        .frame(width: 300)
    }
}

import AppKit
import SwiftUI
import Features

extension Notification.Name {
    /// Posted when the editor font family/size changes in Settings; AppDelegate re-applies it.
    static let editorFontChanged = Notification.Name("CodeDraft.editorFontChanged")
}

/// The standard macOS Settings window (⌘,). A single reused window hosting a tabbed
/// SwiftUI form. Every control is bound to the same UserDefaults key the corresponding
/// feature already reads, so changes take effect without any bespoke plumbing.
@MainActor
final class SettingsWindowController: NSWindowController {

    static let shared = SettingsWindowController()

    private init() {
        let host = NSHostingController(rootView: SettingsView())
        let w = NSWindow(contentViewController: host)
        w.title = "Settings"
        w.styleMask = [.titled, .closable]
        w.isReleasedWhenClosed = false
        w.setContentSize(NSSize(width: 540, height: 380))
        super.init(window: w)
        w.center()
    }
    required init?(coder: NSCoder) { fatalError() }

    func show() {
        NSApp.activate(ignoringOtherApps: true)
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }
}

// MARK: - Root

private struct SettingsView: View {
    var body: some View {
        TabView {
            GeneralPane().tabItem { Label("General", systemImage: "gearshape") }
            AppearancePane().tabItem { Label("Appearance", systemImage: "paintbrush") }
            RunnerPane().tabItem { Label("Runner", systemImage: "play") }
            AboutPane().tabItem { Label("About", systemImage: "info.circle") }
        }
        .frame(width: 540, height: 380)
    }
}

// MARK: - About (brand mark)

private struct AboutPane: View {
    var body: some View {
        VStack {
            Spacer()
            BrandLockup(iconSize: 92)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - General (font)

private struct GeneralPane: View {
    @AppStorage("EditorFontFamily") private var family = EditorFontStore.sfMono
    @AppStorage("EditorFontSize") private var size = 13.0

    private let families = EditorFontStore.monospacedFamilies()

    var body: some View {
        Form {
            Section("Editor Font") {
                Picker("Family", selection: $family) {
                    ForEach(families, id: \.self) { Text($0).tag($0) }
                }
                .onChange(of: family) { _, _ in fontChanged() }

                HStack {
                    Text("Size")
                    Slider(value: $size, in: 9...28, step: 1)
                    Text("\(Int(size)) pt")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(width: 46, alignment: .trailing)
                }
                .onChange(of: size) { _, _ in fontChanged() }
            }
            Section {
                Text("The editor uses a monospaced font by default (SF Mono). Choose any installed fixed-pitch family above.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .padding(20)
    }

    private func fontChanged() {
        NotificationCenter.default.post(name: .editorFontChanged, object: nil)
    }
}

// MARK: - Appearance

private struct AppearancePane: View {
    @AppStorage("appearanceMode") private var mode = "system"       // system | light | dark
    @AppStorage("showsEditorGrid") private var grid = false
    @AppStorage("minimap.isVisible") private var minimap = true
    @AppStorage("NavigatorShowHidden") private var navHidden = false
    @AppStorage("NavigatorIconStyle") private var navIcon = "symbol"

    var body: some View {
        Form {
            Section("Appearance") {
                Picker("Theme", selection: $mode) {
                    Text("System").tag("system")
                    Text("Light").tag("light")
                    Text("Dark").tag("dark")
                }
                .pickerStyle(.segmented)
                .onChange(of: mode) { _, newValue in applyAppearance(newValue) }
            }
            Section("Editor Defaults") {
                Toggle("Show grid in new windows", isOn: $grid)
                Toggle("Show minimap in new windows", isOn: $minimap)
                Text("Applies to windows opened afterward; toggle the current window from the View menu.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("Navigator") {
                Toggle("Show hidden files", isOn: $navHidden)
                Picker("Icons", selection: $navIcon) {
                    Text("Colored Symbols").tag("symbol")
                    Text("Finder Icons").tag("native")
                }
            }
        }
        .formStyle(.grouped)
        .padding(20)
    }

    private func applyAppearance(_ m: String) {
        let d = AppDelegate.shared
        switch m {
        case "light": d?.setAppearanceLight(nil)
        case "dark":  d?.setAppearanceDark(nil)
        default:      d?.setAppearanceSystem(nil)
        }
    }
}

// MARK: - Runner

private struct RunnerPane: View {
    @State private var choice = RunnerSettings.shared.terminalChoice

    var body: some View {
        Form {
            Section("Runner") {
                Picker("Terminal", selection: $choice) {
                    ForEach(TerminalChoice.allCases, id: \.self) { Text($0.displayName).tag($0) }
                }
                .onChange(of: choice) { _, newValue in RunnerSettings.shared.terminalChoice = newValue }
                Text("Where the play button runs scripts. Automatic prefers Ghostty, then iTerm, then Terminal.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .padding(20)
    }
}

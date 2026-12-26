import SwiftUI
#if canImport(Sparkle)
import Sparkle
#endif

@MainActor final class AppServices: NSObject, NSApplicationDelegate {
    let studio = Studio()
    #if canImport(Sparkle)
    private var updater: SPUStandardUpdaterController?
    #endif
    func applicationDidFinishLaunching(_ notification: Notification) {
        #if canImport(Sparkle)
        updater = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
        #endif
        studio.beginPolling()
    }
    var updateAction: (() -> Void)? {
        #if canImport(Sparkle)
        return { [weak self] in self?.updater?.checkForUpdates(nil) }
        #else
        return nil
        #endif
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        studio.endPolling()
        guard studio.running || studio.calibrating || studio.air.refreshing else { return .terminateNow }
        if studio.running || studio.calibrating { studio.stop() }
        Task { @MainActor in
            await studio.air.waitUntilIdle()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}

#if !STUDIO_TEST
@main struct HomeSoundsApp: App {
    @NSApplicationDelegateAdaptor(AppServices.self) private var services
    var body: some Scene {
        Window("HomeSounds Sync", id: "studio") {
            StudioView(studio: services.studio, checkUpdates: services.updateAction)
        }
        .defaultSize(width: 976, height: 712)
        .windowResizability(.contentMinSize)
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button(services.studio.language("설정…", "Settings…")) { services.studio.panel = .settings }
                    .keyboardShortcut(",", modifiers: .command).disabled(services.studio.calibrating)
            }
        }
        MenuBarExtra {
            QuickMenu(studio: services.studio)
        } label: {
            Image(systemName: services.studio.running ? "waveform.circle.fill" : "waveform.circle")
                .accessibilityLabel("HomeSounds Sync")
        }
    }
}

struct QuickMenu: View {
    let studio: Studio
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        let t = studio.language
        Text(studio.stateTitle)
        Button(t("믹서 열기", "Open mixer")) {
            openWindow(id: "studio")
            NSApp.activate(ignoringOtherApps: true)
        }
        Button(studio.running ? t("동기화 중지", "Stop sync") : t("동기화 시작", "Start sync")) {
            studio.toggle()
            if studio.panel != nil || studio.issue != nil {
                openWindow(id: "studio")
                NSApp.activate(ignoringOtherApps: true)
            }
        }.disabled(studio.calibrating || (!studio.running && (!studio.canStart || !studio.musicOpen)))
        if !studio.calibrating, let d = studio.selectedDevice, studio.tuning.enabled.contains(d.uid) {
            Divider()
            let ms = Int(studio.tuning.delay(d.uid))
            Text("\(d.name) · \(ms) ms")
            ForEach([-5, 5], id: \.self) { n in
                Button(n < 0 ? "−5 ms" : "+5 ms") { studio.delay(Double(ms + n), for: d.uid) }
            }
        }
        Divider()
        Button(t("종료", "Quit HomeSounds Sync")) { NSApp.terminate(nil) }
    }
}
#endif

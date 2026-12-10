#if CCW_PREVIEW && CCW_CANVAS
import AppKit
import SwiftUI

struct GuardMenuCanvas: NSViewRepresentable {
    let state: GuardUIState
    var processCount = 2
    var recentlyRecovered = false
    var desktopUpdateSeconds = 0
    var light = false

    func makeNSView(context: Context) -> GuardMenuPanel {
        let panel = GuardMenuPanel(open: {}, recheck: {})
        panel.appearance = NSAppearance(named: light ? .aqua : .darkAqua)
        var snapshot = GuardUISnapshot(
            state: state,
            journalFresh: state == .verified || state == .blocked || state == .paused,
            configured: state != .disabled,
            monitoring: state == .verified || state == .checking,
            lastStatusAt: state == .disabled || state == .checking ? nil : Date()
        )
        snapshot.recentlyRecovered = recentlyRecovered
        snapshot.recentInterruptions = recentlyRecovered ? 1 : 0
        snapshot.desktopUpdateActive = desktopUpdateSeconds > 0 && state == .verified
        snapshot.desktopUpdateRemainingSeconds = desktopUpdateSeconds
        panel.update(snapshot, processCount: processCount, port: 6154, preview: true, startupGrace: true)
        return panel
    }

    func updateNSView(_ nsView: GuardMenuPanel, context: Context) {}
}

struct GuardMainWindowCanvas: NSViewRepresentable {
    var light = false
    var initialTab = 0
    let configure: (PreviewModel) -> Void

    final class Coordinator {
        var delegate: AppDelegate?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        let model = PreviewModel()
        configure(model)
        let delegate = AppDelegate(model: model)
        delegate.selectedPanel = initialTab
        context.coordinator.delegate = delegate
        let view = delegate.buildCanvasRootView(size: NSSize(width: 1060, height: 840))
        view.appearance = NSAppearance(named: light ? .aqua : .darkAqua)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

struct GuardDockBadgeCanvas: View {
    let indicator: GuardMenuIndicator

    var body: some View {
        VStack(spacing: 12) {
            Image(nsImage: GuardDockIcon.image(indicator: indicator, size: 256))
                .resizable()
                .interpolation(.high)
                .frame(width: 136, height: 136)
            Text(verbatim: indicator.shortBadgeTitle)
                .font(.system(size: 13, weight: .semibold))
            Text(verbatim: indicator.title)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(20)
        .frame(width: 240, height: 230)
    }
}

enum GuardPreviewScenarios {
    static func mainProtected() -> some View {
        GuardMainWindowCanvas { $0.enable() }.frame(width: 1060, height: 840).preferredColorScheme(.dark)
    }
    static func mainIdle() -> some View {
        GuardMainWindowCanvas { $0.showIdle() }.frame(width: 1060, height: 840).preferredColorScheme(.dark)
    }
    static func mainPaused() -> some View {
        GuardMainWindowCanvas { $0.showPaused() }.frame(width: 1060, height: 840).preferredColorScheme(.dark)
    }
    static func mainBlocked() -> some View {
        GuardMainWindowCanvas { $0.lock() }.frame(width: 1060, height: 840).preferredColorScheme(.dark)
    }
    static func mainHotReloadReady() -> some View {
        GuardMainWindowCanvas { $0.showHotReloadReady() }.frame(width: 1060, height: 840).preferredColorScheme(.dark)
    }
    static func mainDesktopUpdateWindow() -> some View {
        GuardMainWindowCanvas { $0.showDesktopUpdateWindow() }.frame(width: 1060, height: 840).preferredColorScheme(.dark)
    }
    static func settingsSparkleUpdates() -> some View {
        GuardMainWindowCanvas(initialTab: 3) { $0.enable() }.frame(width: 1060, height: 840).preferredColorScheme(.dark)
    }
    static func mainLight() -> some View {
        GuardMainWindowCanvas(light: true) { $0.enable() }.frame(width: 1060, height: 840).preferredColorScheme(.light)
    }
    static func menuProtected() -> some View {
        GuardMenuCanvas(state: .verified, processCount: 2).frame(width: 380, height: 382).preferredColorScheme(.dark)
    }
    static func menuDesktopUpdateWindow() -> some View {
        GuardMenuCanvas(state: .verified, processCount: 2, desktopUpdateSeconds: 842).frame(width: 380, height: 382).preferredColorScheme(.dark)
    }
    static func menuIdle() -> some View {
        GuardMenuCanvas(state: .verified, processCount: 0).frame(width: 380, height: 382).preferredColorScheme(.dark)
    }
    static func menuChecking() -> some View {
        GuardMenuCanvas(state: .checking, processCount: 2).frame(width: 380, height: 382).preferredColorScheme(.dark)
    }
    static func menuPaused() -> some View {
        GuardMenuCanvas(state: .paused, processCount: 0).frame(width: 380, height: 382).preferredColorScheme(.dark)
    }
    static func menuBlocked() -> some View {
        GuardMenuCanvas(state: .blocked, processCount: 2).frame(width: 380, height: 382).preferredColorScheme(.dark)
    }
    static func menuDisabled() -> some View {
        GuardMenuCanvas(state: .disabled, processCount: 0).frame(width: 380, height: 382).preferredColorScheme(.dark)
    }
    static func dockProtected() -> some View { GuardDockBadgeCanvas(indicator: .protected).preferredColorScheme(.dark) }
    static func dockIdle() -> some View { GuardDockBadgeCanvas(indicator: .idle).preferredColorScheme(.dark) }
    static func dockChecking() -> some View { GuardDockBadgeCanvas(indicator: .checking).preferredColorScheme(.dark) }
    static func dockRecovering() -> some View { GuardDockBadgeCanvas(indicator: .recovering).preferredColorScheme(.dark) }
    static func dockPaused() -> some View { GuardDockBadgeCanvas(indicator: .paused).preferredColorScheme(.dark) }
    static func dockAttention() -> some View { GuardDockBadgeCanvas(indicator: .attention).preferredColorScheme(.dark) }
}

#Preview("Main window · Protected ready") { GuardPreviewScenarios.mainProtected() }
#Preview("Main window · Idle without clients") { GuardPreviewScenarios.mainIdle() }
#Preview("Main window · Paused checks") { GuardPreviewScenarios.mainPaused() }
#Preview("Main window · Blocked connections") { GuardPreviewScenarios.mainBlocked() }
#Preview("Main window · Hot reload ready") { GuardPreviewScenarios.mainHotReloadReady() }
#Preview("Main window · Claude update window") { GuardPreviewScenarios.mainDesktopUpdateWindow() }
#Preview("Settings · Sparkle updates") { GuardPreviewScenarios.settingsSparkleUpdates() }
#Preview("Main window · Light appearance") { GuardPreviewScenarios.mainLight() }
#Preview("Menu bar · Protected ready") { GuardPreviewScenarios.menuProtected() }
#Preview("Menu bar · Claude update window") { GuardPreviewScenarios.menuDesktopUpdateWindow() }
#Preview("Menu bar · Idle without clients") { GuardPreviewScenarios.menuIdle() }
#Preview("Menu bar · Checking startup") { GuardPreviewScenarios.menuChecking() }
#Preview("Menu bar · Paused checks") { GuardPreviewScenarios.menuPaused() }
#Preview("Menu bar · Blocked connections") { GuardPreviewScenarios.menuBlocked() }
#Preview("Menu bar · Disabled protection") { GuardPreviewScenarios.menuDisabled() }
#Preview("Dock icon · Protected ready") { GuardPreviewScenarios.dockProtected() }
#Preview("Dock icon · Idle without clients") { GuardPreviewScenarios.dockIdle() }
#Preview("Dock icon · Checking startup") { GuardPreviewScenarios.dockChecking() }
#Preview("Dock icon · Recovering observation") { GuardPreviewScenarios.dockRecovering() }
#Preview("Dock icon · Paused checks") { GuardPreviewScenarios.dockPaused() }
#Preview("Dock icon · Attention blocked") { GuardPreviewScenarios.dockAttention() }
#endif

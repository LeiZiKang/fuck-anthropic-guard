import AppKit
import Foundation

#if !CCW_UNIT_TESTS
if CommandLine.arguments.contains("--self-test") {
    runGuardTests()
    exit(0)
}

let app = NSApplication.shared
app.appearance = NSAppearance(named: UserDefaults.standard.string(forKey: "GuardAppearance") == "light" ? .aqua : .darkAqua)

#if CCW_PREVIEW
if let i = CommandLine.arguments.firstIndex(of: "--language"),
   CommandLine.arguments.indices.contains(i + 1),
   let language = AppLanguage(rawValue: CommandLine.arguments[i + 1]) {
    L10n.language = language
}
let previewModel = PreviewModel()
if let i = CommandLine.arguments.firstIndex(of: "--preview-state"),
   CommandLine.arguments.indices.contains(i + 1) {
    switch CommandLine.arguments[i + 1] {
    case "paused": previewModel.showPaused()
    case "idle": previewModel.showIdle()
    case "recovering": previewModel.showRecovering()
    case "blocked": previewModel.lock()
    case "disabled": previewModel.disable { _ in }
    case "checking": previewModel.showChecking()
    default: previewModel.enable()
    }
}
if let i = CommandLine.arguments.firstIndex(of: "--appearance"),
   CommandLine.arguments.indices.contains(i + 1) {
    app.appearance = NSAppearance(named: CommandLine.arguments[i + 1] == "dark" ? .darkAqua : .aqua)
}
let delegate = AppDelegate(model: previewModel)
#endif

#if !CCW_PREVIEW
guard geteuid() != 0 else {
    fputs("Run Watcher as the logged-in user, not root.\n", stderr)
    exit(2)
}
let delegate = AppDelegate(model: LiveModel())
#endif

app.delegate = delegate

#if CCW_PREVIEW
private func buildDockShowcaseView() -> NSView {
    let states: [GuardMenuIndicator] = [.protected, .idle, .checking, .recovering, .paused, .attention]
    let root = GuardCard(frame: NSRect(x: 0, y: 0, width: 920, height: 196))
    root.useRecessedFill = true
    let cards = states.map { indicator -> NSView in
        let tile = GuardCard()
        tile.accent = GuardTheme.tone(for: indicator)
        let icon = NSImageView(image: GuardDockIcon.image(indicator: indicator, size: 256))
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: 82),
            icon.heightAnchor.constraint(equalToConstant: 82)
        ])
        let title = NSTextField(labelWithString: indicator.shortBadgeTitle)
        title.font = .systemFont(ofSize: 12, weight: .semibold)
        title.textColor = GuardTheme.ink
        let sub = NSTextField(wrappingLabelWithString: indicator.title)
        sub.font = .systemFont(ofSize: 10)
        sub.textColor = GuardTheme.muted
        sub.alignment = .center
        sub.maximumNumberOfLines = 2
        let col = NSStackView(views: [icon, title, sub])
        col.orientation = .vertical
        col.alignment = .centerX
        col.spacing = 5
        col.translatesAutoresizingMaskIntoConstraints = false
        tile.addSubview(col)
        NSLayoutConstraint.activate([
            col.topAnchor.constraint(equalTo: tile.topAnchor, constant: 14),
            col.leadingAnchor.constraint(equalTo: tile.leadingAnchor, constant: 8),
            col.trailingAnchor.constraint(equalTo: tile.trailingAnchor, constant: -8),
            col.bottomAnchor.constraint(lessThanOrEqualTo: tile.bottomAnchor, constant: -10)
        ])
        return tile
    }
    let row = NSStackView(views: cards)
    row.orientation = .horizontal
    row.distribution = .fillEqually
    row.spacing = 12
    row.translatesAutoresizingMaskIntoConstraints = false
    root.addSubview(row)
    NSLayoutConstraint.activate([
        row.topAnchor.constraint(equalTo: root.topAnchor, constant: 16),
        row.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16),
        row.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),
        row.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -16)
    ])
    return root
}

if let index = CommandLine.arguments.firstIndex(of: "--render-preview"),
   CommandLine.arguments.indices.contains(index + 1) {
    let surface: String = {
        guard let i = CommandLine.arguments.firstIndex(of: "--preview-surface"),
              CommandLine.arguments.indices.contains(i + 1) else { return "window" }
        return CommandLine.arguments[i + 1]
    }()
    let targetView: NSView
    if surface == "menu" {
        let panel = GuardMenuPanel(open: {}, recheck: {})
        panel.appearance = app.appearance
        panel.update(previewModel.presentation, processCount: previewModel.rows.count,
                     port: previewModel.config.proxy?.port, preview: true, startupGrace: true)
        let host = GuardCard(frame: NSRect(origin: .zero, size: GuardMenuPanel.panelSize))
        host.appearance = app.appearance
        panel.frame = host.bounds
        host.addSubview(panel)
        targetView = host
    } else if surface == "dock" {
        let showcase = buildDockShowcaseView()
        showcase.appearance = app.appearance
        targetView = showcase
    } else {
        delegate.renderOnly = true
        delegate.syncSystemDockIcon = false
        delegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
        if let i = CommandLine.arguments.firstIndex(of: "--preview-size"),
           CommandLine.arguments.indices.contains(i + 1) {
            let parts = CommandLine.arguments[i + 1].split(separator: "x").compactMap { Double($0) }
            if parts.count == 2 {
                delegate.window.setContentSize(NSSize(width: parts[0], height: parts[1]))
                delegate.windowDidResize(Notification(name: NSWindow.didResizeNotification))
            }
        }
        guard let view = delegate.window.contentView else { exit(2) }
        targetView = view
    }
    targetView.layoutSubtreeIfNeeded()
    guard let rep = targetView.bitmapImageRepForCachingDisplay(in: targetView.bounds) else { exit(2) }
    targetView.cacheDisplay(in: targetView.bounds, to: rep)
    try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[index + 1]))
    exit(0)
}
#endif

app.run()
#endif

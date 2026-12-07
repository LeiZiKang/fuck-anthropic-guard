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
if let index = CommandLine.arguments.firstIndex(of: "--render-preview"),
   CommandLine.arguments.indices.contains(index + 1) {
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
    delegate.window.contentView?.layoutSubtreeIfNeeded()
    guard let view = delegate.window.contentView,
          let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { exit(2) }
    view.cacheDisplay(in: view.bounds, to: rep)
    try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[index + 1]))
    exit(0)
}
#endif

app.run()
#endif

import AppKit
import Foundation

enum GuardUIState: Equatable {
    case checking, disabled, paused, blocked, verified

    static func resolved(configured: Bool?, active: Bool, blocking: Bool, safe: Bool, monitoring: Bool = true, pending: Bool = false) -> GuardUIState {
        if configured == false { return .disabled }
        if configured == true && !monitoring && !pending { return .paused }
        if !active { return .checking }
        if blocking { return .blocked }
        return safe ? .verified : .checking
    }
}

struct GuardUISnapshot {
    var state: GuardUIState = .checking
    var allowed: Int? = nil
    var denied: Int? = nil
    var unknown: Int? = nil
    var reason = ""
    var notifications = ""
    var events: [GuardConnectionEvent] = []
    var journalAvailable = false
    var journalFresh = false
    var configured: Bool? = nil
    var pending = false
    var monitoring = false
    var lastStatusAt: Date? = nil
    var recentInterruptions = 0
    var lastInterruptionAt: Date? = nil
    var lastInterruptionReason = ""
    var recentlyRecovered = false
    var capacityDetail = ""
    var hotReloadAvailable = false
    var desktopUpdateActive = false
    var desktopUpdateRemainingSeconds = 0
    var desktopVersionUpdated = false

    var pausedExplanation: String {
        L10n.text("连接检查已暂停，Guard不会发放新的连接许可。点击“恢复连接检查”后才会核验路径；继续等待或重开App不会自动恢复。", "Connection checks are paused; Guard will not issue new connection permission. Choose Resume checks to verify the route. Waiting or reopening the app will not resume checks.") + "\n" +
        (journalFresh ? L10n.text("过滤器状态已同步；仍需重新核验路径才能启动Claude。", "Filter status is synchronized; route verification is still required before starting Claude.") : L10n.text("尚未取得过滤器的实时执行确认，请保持Claude关闭。", "Live filter enforcement has not been confirmed. Keep Claude closed."))
    }

    var displayedReason: String { state == .paused ? pausedExplanation : reason }
    var canEdit: Bool { configured == false && !pending }
    var canEnable: Bool { !pending && !monitoring && state != .verified && configured != nil }
    var canHotReload: Bool { configured == true && journalFresh && !pending && hotReloadAvailable }
    var canStartDesktopUpdate: Bool { state == .verified && configured == true && monitoring && journalFresh && !pending && !desktopUpdateActive }

    static func formattedCountdown(_ seconds: Int) -> String {
        let clamped = max(0, seconds)
        return String(format: "%02d:%02d", clamped / 60, clamped % 60)
    }
}

/// Single presentation indicator shared by both the menu bar and the Dock icon.
/// Never grants a connection lease or changes filtering; green requires verified, fresh protection.
enum GuardMenuIndicator: CaseIterable, Equatable {
    case idle, checking, paused, recovering, protected, attention

    static func resolve(_ snapshot: GuardUISnapshot, processCount: Int, startupGrace: Bool) -> Self {
        if snapshot.state == .paused { return .paused }
        if snapshot.state == .disabled || snapshot.state == .blocked { return .attention }
        if snapshot.state == .verified && snapshot.journalFresh {
            if snapshot.recentlyRecovered { return .recovering }
            return processCount == 0 ? .idle : .protected
        }
        if snapshot.state == .checking && snapshot.lastStatusAt == nil && startupGrace { return .checking }
        return .attention
    }

    var isVerifiedGreen: Bool { self == .protected }

    var color: NSColor {
        switch self {
        case .idle: return .systemBlue
        case .checking, .recovering: return .systemYellow
        case .protected: return .systemGreen
        case .attention, .paused: return .systemRed
        }
    }

    var badgeFillColor: NSColor {
        switch self {
        case .idle: return NSColor(srgbRed: 0.16, green: 0.50, blue: 0.92, alpha: 1)
        case .checking, .recovering: return NSColor(srgbRed: 0.95, green: 0.72, blue: 0.14, alpha: 1)
        case .protected: return NSColor(srgbRed: 0.18, green: 0.72, blue: 0.36, alpha: 1)
        case .attention, .paused: return NSColor(srgbRed: 0.86, green: 0.24, blue: 0.22, alpha: 1)
        }
    }

    var badgeSymbolColor: NSColor {
        switch self {
        case .checking, .recovering: return NSColor(srgbRed: 0.14, green: 0.13, blue: 0.10, alpha: 1)
        case .idle, .protected, .paused, .attention: return .white
        }
    }

    var symbol: String {
        switch self {
        case .idle: return "pause.circle.fill"
        case .checking: return "clock.fill"
        case .paused: return "pause.circle.fill"
        case .recovering: return "exclamationmark.circle.fill"
        case .protected: return "checkmark.shield.fill"
        case .attention: return "exclamationmark.shield.fill"
        }
    }

    var glyphSymbol: String {
        switch self {
        case .idle: return "checkmark"
        case .checking: return "clock"
        case .paused: return "pause.fill"
        case .recovering: return "exclamationmark"
        case .protected: return "checkmark"
        case .attention: return "exclamationmark"
        }
    }

    var title: String {
        switch self {
        case .idle: return L10n.text("空闲 · 未发现 Claude 进程", "Idle · No Claude processes")
        case .checking: return L10n.text("正在检查 · 尚未确认保护", "Checking · Protection unconfirmed")
        case .paused: return L10n.text("检查已暂停 · 等待手动恢复", "Checks paused · Resume manually")
        case .recovering: return L10n.text("已恢复 · 观察稳定性", "Recovered · Observing stability")
        case .protected: return L10n.text("保护就绪 · Claude 正在运行", "Protected · Claude is running")
        case .attention: return L10n.text("需要注意 · 查看保护状态", "Attention · Check protection")
        }
    }

    var shortBadgeTitle: String {
        switch self {
        case .idle: return L10n.text("就绪 · 空闲", "Ready · Idle")
        case .checking: return L10n.text("检查中", "Checking")
        case .paused: return L10n.text("已暂停", "Paused")
        case .recovering: return L10n.text("恢复观察", "Observing")
        case .protected: return L10n.text("保护就绪", "Protected")
        case .attention: return L10n.text("需要注意", "Attention")
        }
    }

    func image() -> NSImage? {
        let config = NSImage.SymbolConfiguration(pointSize: 16, weight: .semibold)
            .applying(NSImage.SymbolConfiguration(paletteColors: (self == .checking || self == .recovering) ? [color] : [.white, color]))
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)?.withSymbolConfiguration(config)
        image?.isTemplate = false
        return image
    }
}

/// Renders the Dock application icon into a display-scale-independent bitmap matching `GuardMenuIndicator`.
enum GuardDockIcon {
    private static func drawVectorShield(size: CGFloat) {
        NSGraphicsContext.saveGraphicsState()
        let transform = NSAffineTransform()
        transform.scale(by: size / 1024.0)
        transform.concat()
        let tile = NSBezierPath(roundedRect: NSRect(x: 48, y: 48, width: 928, height: 928), xRadius: 218, yRadius: 218)
        NSColor(srgbRed: 0.149, green: 0.149, blue: 0.141, alpha: 1).setFill()
        tile.fill()
        let inset = NSBezierPath(roundedRect: NSRect(x: 62, y: 62, width: 900, height: 900), xRadius: 208, yRadius: 208)
        NSColor(srgbRed: 0.30, green: 0.30, blue: 0.28, alpha: 0.8).setStroke()
        inset.lineWidth = 3
        inset.stroke()
        let shield = NSBezierPath()
        shield.move(to: NSPoint(x: 512, y: 804))
        shield.curve(to: NSPoint(x: 286, y: 717), controlPoint1: NSPoint(x: 441, y: 775), controlPoint2: NSPoint(x: 356, y: 735))
        shield.line(to: NSPoint(x: 302, y: 477))
        shield.curve(to: NSPoint(x: 512, y: 237), controlPoint1: NSPoint(x: 310, y: 365), controlPoint2: NSPoint(x: 424, y: 282))
        shield.curve(to: NSPoint(x: 722, y: 477), controlPoint1: NSPoint(x: 600, y: 282), controlPoint2: NSPoint(x: 714, y: 365))
        shield.line(to: NSPoint(x: 738, y: 717))
        shield.curve(to: NSPoint(x: 512, y: 804), controlPoint1: NSPoint(x: 668, y: 735), controlPoint2: NSPoint(x: 583, y: 775))
        shield.close()
        NSColor(srgbRed: 0.851, green: 0.467, blue: 0.341, alpha: 1).setFill()
        shield.fill()
        let gate = NSBezierPath()
        gate.move(to: NSPoint(x: 616, y: 584))
        gate.curve(to: NSPoint(x: 440, y: 650), controlPoint1: NSPoint(x: 580, y: 664), controlPoint2: NSPoint(x: 482, y: 678))
        gate.curve(to: NSPoint(x: 409, y: 474), controlPoint1: NSPoint(x: 374, y: 611), controlPoint2: NSPoint(x: 372, y: 524))
        gate.curve(to: NSPoint(x: 597, y: 446), controlPoint1: NSPoint(x: 449, y: 425), controlPoint2: NSPoint(x: 541, y: 414))
        gate.line(to: NSPoint(x: 597, y: 521))
        gate.line(to: NSPoint(x: 523, y: 521))
        gate.lineWidth = 44
        gate.lineCapStyle = .round
        gate.lineJoinStyle = .round
        NSColor(srgbRed: 1, green: 0.97, blue: 0.90, alpha: 1).setStroke()
        gate.stroke()
        NSGraphicsContext.restoreGraphicsState()
    }

    static func bitmap(base: NSImage? = nil, indicator: GuardMenuIndicator, pixels: Int = 512) -> NSBitmapImageRep {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let size = CGFloat(pixels)
        rep.size = NSSize(width: size, height: size)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGraphicsContext.current?.imageInterpolation = .high
        NSColor.clear.setFill()
        NSRect(x: 0, y: 0, width: size, height: size).fill()

        if let base {
            base.draw(in: NSRect(x: 0, y: 0, width: size, height: size), from: .zero, operation: .sourceOver, fraction: 1)
        } else {
            drawVectorShield(size: size)
        }

        let badgeDiameter = size * 0.31
        let haloPadding = size * 0.028
        let margin = size * 0.045
        let badgeRect = NSRect(x: size - badgeDiameter - margin, y: margin, width: badgeDiameter, height: badgeDiameter)
        let halo = NSBezierPath(ovalIn: badgeRect.insetBy(dx: -haloPadding, dy: -haloPadding))
        NSColor(srgbRed: 0.12, green: 0.12, blue: 0.11, alpha: 0.96).setFill()
        halo.fill()

        let disc = NSBezierPath(ovalIn: badgeRect)
        indicator.badgeFillColor.setFill()
        disc.fill()

        let rim = NSBezierPath(ovalIn: badgeRect.insetBy(dx: size * 0.006, dy: size * 0.006))
        NSColor.white.withAlphaComponent(0.28).setStroke()
        rim.lineWidth = max(1.5, size * 0.010)
        rim.stroke()

        let symbolConfig = NSImage.SymbolConfiguration(pointSize: badgeDiameter * 0.44, weight: .bold)
            .applying(NSImage.SymbolConfiguration(hierarchicalColor: indicator.badgeSymbolColor))
        if let glyph = NSImage(systemSymbolName: indicator.glyphSymbol, accessibilityDescription: indicator.title)?
            .withSymbolConfiguration(symbolConfig) {
            let glyphSize = glyph.size
            let drawRect = NSRect(x: badgeRect.midX - glyphSize.width / 2,
                                  y: badgeRect.midY - glyphSize.height / 2,
                                  width: glyphSize.width,
                                  height: glyphSize.height)
            glyph.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 1)
        }
        NSGraphicsContext.restoreGraphicsState()
        return rep
    }

    static func image(base: NSImage? = nil, indicator: GuardMenuIndicator, size: CGFloat = 512) -> NSImage {
        let rep = bitmap(base: base, indicator: indicator, pixels: max(64, Int(size.rounded())))
        let canvas = NSImage(size: NSSize(width: size, height: size))
        canvas.addRepresentation(rep)
        canvas.accessibilityDescription = "Guard · " + indicator.title
        canvas.isTemplate = false
        return canvas
    }
}

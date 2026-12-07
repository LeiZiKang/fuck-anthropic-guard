import AppKit
import Foundation

enum GuardTheme {
    static func adaptive(_ name: String, light: UInt32, dark: UInt32, alpha: CGFloat = 1) -> NSColor {
        NSColor(name: NSColor.Name(name)) { appearance in
            let h = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat((h >> 16) & 255) / 255,
                           green: CGFloat((h >> 8) & 255) / 255,
                           blue: CGFloat(h & 255) / 255,
                           alpha: alpha)
        }
    }

    static let canvas = adaptive("GuardCanvas", light: 0xF5F3EC, dark: 0x20201E)
    static let card = adaptive("GuardPaper", light: 0xFFFEFA, dark: 0x2A2A27)
    static let recessed = adaptive("GuardRecessed", light: 0xEFECE3, dark: 0x232320)
    static let ink = adaptive("GuardInk", light: 0x2A2924, dark: 0xFAF9F5)
    static let muted = adaptive("GuardMuted", light: 0x6E6A60, dark: 0xB8B5AA)
    static let line = adaptive("GuardLine", light: 0xDED9CD, dark: 0x3F3E39)
    static let clay = adaptive("GuardClay", light: 0xB24B2E, dark: 0xE88F71)
    static let sage = adaptive("GuardSage", light: 0x356944, dark: 0x8FD19E)
    static let amber = adaptive("GuardAmber", light: 0x996515, dark: 0xF0C25E)
    static let cobalt = adaptive("GuardCobalt", light: 0x2B5B9E, dark: 0x7EB3F7)

    static func editorial(_ size: CGFloat) -> NSFont {
        NSFont(name: "Georgia", size: size) ?? .systemFont(ofSize: size, weight: .medium)
    }

    static func mono(_ size: CGFloat, weight: NSFont.Weight = .regular) -> NSFont {
        .monospacedSystemFont(ofSize: size, weight: weight)
    }

    static func tone(for indicator: GuardMenuIndicator) -> NSColor {
        switch indicator {
        case .protected: return sage
        case .idle: return cobalt
        case .checking, .recovering: return amber
        case .paused, .attention: return clay
        }
    }
}

final class TopAlignedStack: NSStackView {
    override var isFlipped: Bool { true }
}

class GuardCard: NSView {
    var accent: NSColor? { didSet { needsDisplay = true } }
    var useRecessedFill = false { didSet { needsDisplay = true } }
    var cornerRadiusValue: CGFloat = 12 { didSet { layer?.cornerRadius = cornerRadiusValue } }

    override var wantsUpdateLayer: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 12
        layer?.borderWidth = 1
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func updateLayer() {
        let baseFill = useRecessedFill ? GuardTheme.recessed : GuardTheme.card
        layer?.backgroundColor = baseFill.cgColor
        if let accent {
            layer?.borderColor = accent.withAlphaComponent(0.38).cgColor
            layer?.borderWidth = 1.25
        } else {
            layer?.borderColor = GuardTheme.line.cgColor
            layer?.borderWidth = 1
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}

/// Capsule status or decision badge with subtle tinted background and border.
final class GuardStatusPill: NSView {
    private let iconView = NSImageView()
    private let titleField = NSTextField(labelWithString: "")
    private var tint: NSColor = GuardTheme.muted

    override var wantsUpdateLayer: Bool { true }

    init(compact: Bool = false) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = compact ? 9 : 11
        layer?.borderWidth = 1
        iconView.symbolConfiguration = .init(pointSize: compact ? 10 : 11, weight: .semibold)
        iconView.setContentHuggingPriority(.required, for: .horizontal)
        titleField.font = .systemFont(ofSize: compact ? 11 : 11.5, weight: .semibold)
        titleField.lineBreakMode = .byTruncatingTail
        let row = NSStackView(views: [iconView, titleField])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = compact ? 4 : 6
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        let hPad: CGFloat = compact ? 8 : 10
        let vPad: CGFloat = compact ? 3 : 4
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: hPad),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -hPad),
            row.topAnchor.constraint(equalTo: topAnchor, constant: vPad),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -vPad)
        ])
        setContentHuggingPriority(.required, for: .horizontal)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(title: String, symbol: String?, color: NSColor) {
        tint = color
        titleField.stringValue = title
        titleField.textColor = color
        if let symbol {
            iconView.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
            iconView.contentTintColor = color
            iconView.isHidden = false
        } else {
            iconView.isHidden = true
        }
        setAccessibilityLabel(title)
        needsDisplay = true
    }

    override func updateLayer() {
        layer?.backgroundColor = tint.withAlphaComponent(0.13).cgColor
        layer?.borderColor = tint.withAlphaComponent(0.32).cgColor
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}

/// Interactive summary metric card in the main dashboard.
final class GuardMetric: GuardCard {
    let value = NSTextField(labelWithString: "—")
    let caption = NSTextField(labelWithString: "")
    let actionButton = NSButton()
    private let badgeView = NSView()
    private let iconView = NSImageView()
    private let metricColor: NSColor
    var isSelectedFilter = false {
        didSet { accent = isSelectedFilter ? metricColor : nil }
    }

    init(title: String, subtitle: String, symbol: String, color: NSColor) {
        self.metricColor = color
        super.init(frame: .zero)
        badgeView.wantsLayer = true
        badgeView.layer?.cornerRadius = 7
        badgeView.translatesAutoresizingMaskIntoConstraints = false
        badgeView.widthAnchor.constraint(equalToConstant: 26).isActive = true
        badgeView.heightAnchor.constraint(equalToConstant: 26).isActive = true

        iconView.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        iconView.symbolConfiguration = .init(pointSize: 12.5, weight: .semibold)
        iconView.contentTintColor = color
        iconView.translatesAutoresizingMaskIntoConstraints = false
        badgeView.addSubview(iconView)
        NSLayoutConstraint.activate([
            iconView.centerXAnchor.constraint(equalTo: badgeView.centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: badgeView.centerYAnchor)
        ])

        actionButton.title = title + " ›"
        actionButton.isBordered = false
        actionButton.font = .systemFont(ofSize: 12.5, weight: .semibold)
        actionButton.contentTintColor = GuardTheme.ink
        actionButton.setAccessibilityLabel(title)

        let heading = NSStackView(views: [badgeView, actionButton])
        heading.orientation = .horizontal
        heading.alignment = .centerY
        heading.spacing = 8

        value.font = GuardTheme.editorial(28)
        value.textColor = GuardTheme.ink

        caption.stringValue = subtitle
        caption.font = .systemFont(ofSize: 11)
        caption.textColor = GuardTheme.muted
        caption.lineBreakMode = .byTruncatingTail

        let stack = NSStackView(views: [heading, value, caption])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -16),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 14),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -13)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func updateLayer() {
        super.updateLayer()
        badgeView.layer?.backgroundColor = metricColor.withAlphaComponent(0.14).cgColor
    }
}

/// Visual 4-stage route pipeline strip inside the Hero status card.
final class GuardRouteStripView: GuardCard {
    private let endpointLabel = NSTextField(labelWithString: "")
    private let policyLabel = NSTextField(labelWithString: "")
    private let syncLabel = NSTextField(labelWithString: "")

    init() {
        super.init(frame: .zero)
        useRecessedFill = true
        cornerRadiusValue = 9

        let claudeTag = Self.stageChip(symbol: "sparkles", text: "Claude", mono: false)
        let filterTag = Self.stageChip(symbol: "shield.lefthalf.filled", text: L10n.text("Guard 过滤", "Guard Filter"), mono: false)

        endpointLabel.font = GuardTheme.mono(11.5, weight: .medium)
        endpointLabel.textColor = GuardTheme.ink
        let endpointWrap = Self.wrapChip(symbol: "network", label: endpointLabel)

        policyLabel.font = GuardTheme.mono(11.5, weight: .semibold)
        policyLabel.textColor = GuardTheme.ink
        let policyWrap = Self.wrapChip(symbol: "lock.fill", label: policyLabel)

        syncLabel.font = GuardTheme.mono(11, weight: .regular)
        syncLabel.textColor = GuardTheme.muted
        syncLabel.alignment = .right
        syncLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let row = NSStackView(views: [
            claudeTag, Self.arrow(), filterTag, Self.arrow(), endpointWrap, Self.arrow(), policyWrap, NSView(), syncLabel
        ])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 7
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            row.topAnchor.constraint(equalTo: topAnchor, constant: 9),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -9)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func update(port: UInt16?, policy: String, lastStatusAt: Date?, fresh: Bool) {
        endpointLabel.stringValue = port.map { "127.0.0.1:\($0)" } ?? L10n.text("入口未配置", "Unconfigured")
        policyLabel.stringValue = policy.isEmpty ? L10n.text("策略待配置", "No policy") : policy
        if let date = lastStatusAt {
            let f = DateFormatter(); f.dateFormat = "HH:mm:ss"
            syncLabel.stringValue = L10n.text("同步 ", "Sync ") + f.string(from: date) + (fresh ? "" : L10n.text(" · 过期", " · stale"))
            syncLabel.textColor = fresh ? GuardTheme.muted : GuardTheme.clay
        } else {
            syncLabel.stringValue = L10n.text("等待过滤器心跳", "No filter heartbeat")
            syncLabel.textColor = GuardTheme.muted
        }
    }

    private static func arrow() -> NSTextField {
        let label = NSTextField(labelWithString: "→")
        label.font = .systemFont(ofSize: 11, weight: .medium)
        label.textColor = GuardTheme.muted
        label.setContentHuggingPriority(.required, for: .horizontal)
        return label
    }

    private static func stageChip(symbol: String, text: String, mono: Bool) -> NSView {
        let label = NSTextField(labelWithString: text)
        label.font = mono ? GuardTheme.mono(11.5, weight: .medium) : .systemFont(ofSize: 11.5, weight: .medium)
        label.textColor = GuardTheme.ink
        return wrapChip(symbol: symbol, label: label)
    }

    private static func wrapChip(symbol: String, label: NSTextField) -> NSView {
        let icon = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil) ?? NSImage())
        icon.symbolConfiguration = .init(pointSize: 10.5, weight: .semibold)
        icon.contentTintColor = GuardTheme.muted
        icon.setContentHuggingPriority(.required, for: .horizontal)
        label.setContentHuggingPriority(.required, for: .horizontal)
        let stack = NSStackView(views: [icon, label])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 4
        return stack
    }
}

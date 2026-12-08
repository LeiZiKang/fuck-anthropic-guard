import AppKit
import Foundation

/// Non-modal inspector popover for connection event details and coverage notes.
final class GuardInfoPopover: NSObject {
    private let popover = NSPopover()
    private var payloadToCopy: String?
    private weak var copyButtonRef: NSButton?

    func showEvent(_ event: GuardConnectionEvent, relativeTo positioningView: NSView) {
        let formatted = GuardEventFormatter.formattedDetail(event)
        payloadToCopy = formatted
        let isAllowed = event.decision == "allow"
        let pill = GuardStatusPill(compact: true)
        pill.configure(title: isAllowed ? L10n.text("允许连接", "Allowed") : L10n.text("拒绝 / 撤销", "Denied / revoked"),
                       symbol: isAllowed ? "checkmark" : "xmark",
                       color: isAllowed ? GuardTheme.sage : GuardTheme.clay)

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss Z"
        let timeLabel = Self.label(formatter.string(from: Date(timeIntervalSince1970: event.timestamp)), mono: true, muted: true)
        let header = NSStackView(views: [pill, NSView(), timeLabel])
        header.orientation = .horizontal
        header.alignment = .centerY

        let clientTitle = Self.label("\(GuardEventFormatter.clientDisplayName(event.client))  (PID \(event.pid))", size: 13.5, weight: .semibold)
        let bundleLine = Self.label(event.client, size: 11.5, mono: true, muted: true)
        let routeLine = Self.label("\(event.transport)  →  \(event.destination)", size: 12, mono: true)
        let divider = NSBox(); divider.boxType = .separator
        let reasonLine = Self.label(L10n.text("判定原因：", "Verdict reason: ") + GuardEventFormatter.reasonTitle(event.reason), size: 12)
        let triggerLine = Self.label(L10n.text("触发依据：", "Trigger: ") + GuardEventFormatter.causeTitle(event.cause), size: 11.5, muted: true)

        let copyBtn = NSButton(title: L10n.text("复制明细", "Copy details"), target: self, action: #selector(copyPayload))
        copyBtn.bezelStyle = .rounded
        copyBtn.controlSize = .small
        copyBtn.image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: nil)
        copyBtn.imagePosition = .imageLeading
        copyButtonRef = copyBtn

        let footer = NSStackView(views: [NSView(), copyBtn])
        footer.orientation = .horizontal

        let stack = NSStackView(views: [header, clientTitle, bundleLine, routeLine, divider, reasonLine, triggerLine, footer])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        for item in [header, divider, reasonLine, triggerLine, footer] {
            item.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        present(stack: stack, width: 390, relativeTo: positioningView)
    }

    func showNote(title: String, body: String, relativeTo positioningView: NSView) {
        payloadToCopy = nil
        let heading = Self.label(title, size: 13.5, weight: .semibold)
        let detail = Self.label(body, size: 12, muted: true)
        let stack = NSStackView(views: [heading, detail])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        detail.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        present(stack: stack, width: 370, relativeTo: positioningView)
    }

    func close() {
        if popover.isShown { popover.close() }
    }

    private func present(stack: NSStackView, width: CGFloat, relativeTo view: NSView) {
        close()
        let host = NSView()
        stack.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(stack)
        NSLayoutConstraint.activate([
            host.widthAnchor.constraint(equalToConstant: width),
            stack.leadingAnchor.constraint(equalTo: host.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: host.trailingAnchor, constant: -16),
            stack.topAnchor.constraint(equalTo: host.topAnchor, constant: 14),
            stack.bottomAnchor.constraint(equalTo: host.bottomAnchor, constant: -14)
        ])
        host.layoutSubtreeIfNeeded()
        let controller = NSViewController()
        controller.view = host
        popover.contentViewController = controller
        popover.behavior = .transient
        popover.show(relativeTo: view.bounds, of: view, preferredEdge: .maxY)
    }

    @objc private func copyPayload() {
        guard let payloadToCopy else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(payloadToCopy, forType: .string)
        copyButtonRef?.title = L10n.text("已复制", "Copied")
    }

    private static func label(_ value: String, size: CGFloat = 11.5, weight: NSFont.Weight = .regular, mono: Bool = false, muted: Bool = false) -> NSTextField {
        let field = NSTextField(wrappingLabelWithString: value)
        field.font = mono ? GuardTheme.mono(size, weight: weight) : .systemFont(ofSize: size, weight: weight)
        field.textColor = muted ? GuardTheme.muted : GuardTheme.ink
        return field
    }
}

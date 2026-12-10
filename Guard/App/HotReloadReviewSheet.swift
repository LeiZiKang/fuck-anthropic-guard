import AppKit
import Foundation

/// Review modal shown before committing a controlled hot-reload binding update.
/// Never reveals proxy credentials; displays only digests, endpoint, policy, exits, and section counts.
final class HotReloadReviewSheet {
    private let proposal: HotReloadProposal

    init(proposal: HotReloadProposal) {
        self.proposal = proposal
    }

    func run() -> Bool {
        let alert = NSAlert()
        alert.messageText = L10n.text("审阅并热更新配置绑定", "Review and hot-reload binding")
        alert.informativeText = L10n.text(
            "过滤器将在整个审阅与同步期间保持启用并持续阻断，不会出现无保护空窗。批准后，Guard 会再次核验当前 Surge 配置是否与下方摘要完全一致，随后原子同步给系统过滤扩展。",
            "The system filter remains enabled and blocking throughout review and sync with no unprotected gap. On approval, Guard re-verifies that Surge still matches the digest below before atomically syncing the extension."
        )
        alert.addButton(withTitle: GuardString.cancel.text)
        alert.addButton(withTitle: L10n.text("批准并热更新", "Approve & Hot Reload"))
        alert.accessoryView = buildSummaryView()
        return alert.runModal() == .alertSecondButtonReturn
    }

    private func buildSummaryView() -> NSView {
        let rows: [(String, String)] = [
            (L10n.text("专用入口", "Dedicated endpoint"), proposal.endpoint.label),
            (L10n.text("受保护策略", "Pinned policy"), proposal.surgePolicy),
            (L10n.text("预期出口 IP", "Expected exit IP"), proposal.expectedExitAddresses.joined(separator: ", ")),
            (L10n.text("原配置摘要", "Previous digest"), HotReloadProposal.shortDigest(proposal.previousDigest)),
            (L10n.text("新配置摘要", "Candidate digest"), HotReloadProposal.shortDigest(proposal.candidateDigest)),
            (L10n.text("配置区块统计", "Profile sections"), proposal.sectionSummaryText)
        ]

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false

        for (label, value) in rows {
            let key = NSTextField(labelWithString: label)
            key.font = .systemFont(ofSize: 11.5, weight: .medium)
            key.textColor = GuardTheme.muted
            key.widthAnchor.constraint(equalToConstant: 105).isActive = true

            let val = NSTextField(wrappingLabelWithString: value)
            val.font = GuardTheme.mono(11.5, weight: .medium)
            val.textColor = GuardTheme.ink
            val.widthAnchor.constraint(equalToConstant: 295).isActive = true

            let row = NSStackView(views: [key, val])
            row.orientation = .horizontal
            row.alignment = .firstBaseline
            row.spacing = 8
            stack.addArrangedSubview(row)
        }

        let note = NSTextField(wrappingLabelWithString: L10n.text(
            "如审阅期间 Surge 再次改动或控制通道中断，本次热更新将自动取消并回滚，连接继续保持阻断。",
            "If Surge changes again during review or the control channel drops, commit cancels and rolls back while connections stay blocked."
        ))
        note.font = .systemFont(ofSize: 11)
        note.textColor = GuardTheme.muted
        note.widthAnchor.constraint(equalToConstant: 408).isActive = true
        stack.addArrangedSubview(note)

        let card = GuardCard()
        card.useRecessedFill = true
        card.cornerRadiusValue = 8
        card.frame = NSRect(x: 0, y: 0, width: 432, height: 196)
        card.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -12),
            stack.topAnchor.constraint(equalTo: card.topAnchor, constant: 10),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -10)
        ])
        card.layoutSubtreeIfNeeded()
        let fitted = stack.fittingSize
        card.frame = NSRect(x: 0, y: 0, width: 432, height: max(180, fitted.height + 24))
        return card
    }
}

import AppKit
import Foundation

enum EndpointInputProblem: Error, Equatable {
    case port, reservedPort, exits, policy

    var fieldIndex: Int {
        switch self {
        case .port, .reservedPort: return 0
        case .exits: return 1
        case .policy: return 2
        }
    }

    var message: String {
        switch self {
        case .port: return L10n.text("端口请输入 1–65535 的整数，例如 6154。", "Enter a whole-number port from 1 to 65535, such as 6154.")
        case .reservedPort: return L10n.text("6152、6153、6162、6163 是共享或旧版端口，请使用专用端口。", "6152, 6153, 6162 and 6163 are shared or legacy ports. Use a dedicated port.")
        case .exits: return L10n.text("请输入有效的 IPv4 或 IPv6 出口地址；多个地址用逗号分隔，最多 16 个。", "Enter valid IPv4 or IPv6 egress addresses, separated by commas if needed (up to 16).")
        case .policy: return L10n.text("请输入受保护策略名称；不能为 DIRECT、REJECT、PROXY，也不能包含逗号或换行。", "Enter the protected policy name without commas or line breaks. DIRECT, REJECT and PROXY are not valid names.")
        }
    }
}

enum EndpointFormInput {
    static func validate(port: String, exits: String, policy: String) -> Result<RouteRequirements, EndpointInputProblem> {
        let port = port.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !port.isEmpty, port.utf8.allSatisfy({ (48...57).contains($0) }), let number = UInt16(port), number > 0 else { return .failure(.port) }
        guard ![6152, 6153, 6162, 6163].contains(number) else { return .failure(.reservedPort) }
        guard var value = RouteRequirements.parse(proxyAddress: "127.0.0.1", proxyPort: String(number), exits: exits) else { return .failure(.exits) }
        let policy = policy.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !policy.isEmpty, !policy.contains(where: { ",\n\r".contains($0) }), !["DIRECT", "REJECT", "PROXY"].contains(policy.uppercased()) else { return .failure(.policy) }
        value.surgePolicy = policy
        value.expectedProfileDigest = String(repeating: "0", count: 64)
        return .success(value)
    }
}

final class EndpointSettingsEditor: NSObject {
    private let alert = NSAlert()
    private var fields: [NSTextField] = []
    private let errorLabel = NSTextField(wrappingLabelWithString: " ")
    private var validated: RouteRequirements?

    init(config: RouteRequirements) {
        super.init()
        alert.messageText = GuardString.settingsTitle.text
        alert.informativeText = GuardString.settingsHelp.text
        let view = NSStackView()
        view.orientation = .vertical
        view.alignment = .leading
        view.spacing = 8
        let values: [(String, String, String)] = [
            (GuardString.port.text, String(config.proxy?.port ?? 6154), "6154"),
            (GuardString.exitIP.text, config.expectedExitAddresses.joined(separator: ", "), "203.0.113.10"),
            (GuardString.policy.text, config.surgePolicy.isEmpty ? "CLAUDE-LOCKED" : config.surgePolicy, "CLAUDE-LOCKED")
        ]
        for (label, value, placeholder) in values {
            let title = NSTextField(labelWithString: label)
            title.font = .systemFont(ofSize: 12, weight: .semibold)
            title.textColor = GuardTheme.ink
            view.addArrangedSubview(title)
            let field = NSTextField(string: value)
            field.placeholderString = placeholder
            field.font = GuardTheme.mono(12.5)
            field.widthAnchor.constraint(equalToConstant: 440).isActive = true
            field.setAccessibilityLabel(label)
            view.addArrangedSubview(field)
            fields.append(field)
        }
        errorLabel.textColor = GuardTheme.clay
        errorLabel.font = .systemFont(ofSize: 12, weight: .medium)
        errorLabel.widthAnchor.constraint(equalToConstant: 440).isActive = true
        errorLabel.heightAnchor.constraint(equalToConstant: 44).isActive = true
        view.addArrangedSubview(errorLabel)
        view.frame = NSRect(x: 0, y: 0, width: 440, height: 260)
        alert.accessoryView = view
        let cancel = alert.addButton(withTitle: GuardString.cancel.text)
        cancel.keyEquivalent = "\u{1b}"
        let save = alert.addButton(withTitle: GuardString.save.text)
        save.keyEquivalent = "\r"
        save.target = self
        save.action = #selector(validateAndSubmit)
    }

    @objc private func validateAndSubmit() {
        switch EndpointFormInput.validate(port: fields[0].stringValue, exits: fields[1].stringValue, policy: fields[2].stringValue) {
        case .failure(let issue):
            errorLabel.stringValue = issue.message
            errorLabel.setAccessibilityLabel(issue.message)
            alert.window.makeFirstResponder(fields[issue.fieldIndex])
            fields[issue.fieldIndex].selectText(nil)
        case .success(let value):
            validated = value
            NSApp.stopModal(withCode: .alertSecondButtonReturn)
        }
    }

    func run() -> RouteRequirements? {
        let result = alert.runModal()
        alert.window.orderOut(nil)
        return result == .alertSecondButtonReturn ? validated : nil
    }
}

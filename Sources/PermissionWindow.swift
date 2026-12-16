import AppKit

enum SetupState: Equatable {
    case permission, eventAccess, ready, problem(String)
    var title: String {
        switch self {
        case .permission: return "키보드 제어를 허용해 주세요"
        case .eventAccess: return "키보드 제어 권한을 확인해 주세요"
        case .ready: return "한영 전환 준비 완료"
        case .problem: return "한영 전환을 시작하지 못했습니다"
        }
    }
    var detail: String {
        switch self {
        case .permission: return "시스템 설정에서 gksdud를 허용해 주세요\n이미 켰다면 목록에서 제거한 뒤 다시 추가해 주세요"
        case .eventAccess: return "이미 허용했다면 앱을 다시 실행해 주세요\n계속되면 목록에서 제거한 뒤 다시 추가해 주세요"
        case .ready: return "Caps Lock으로 한영 전환\n앱을 닫아도 백그라운드에서 동작합니다"
        case .problem(let message): return message
        }
    }
    var action: String {
        switch self {
        case .permission: return "시스템 설정 열기"
        case .eventAccess: return "권한 다시 확인"
        case .ready: return "닫기"
        case .problem: return "다시 시도"
        }
    }
}

final class PermissionWindow {
    let window: NSWindow
    private let heading = NSTextField(labelWithString: "")
    private let detail = NSTextField(wrappingLabelWithString: "")
    private let button = NSButton(title: "", target: nil, action: nil)
    private let login = NSButton(checkboxWithTitle: "로그인 시 자동 실행", target: nil, action: nil)
    var onLoginChange: ((Bool) -> Void)?
    var onAction: (() -> Void)?
    private(set) var state: SetupState?

    init() {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 240),
                          styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "gksdud"
        window.isReleasedWhenClosed = false
        window.center()
        let key = NSTextField(labelWithString: "한 ↔ A")
        key.font = .systemFont(ofSize: 20, weight: .regular)
        key.textColor = .secondaryLabelColor
        heading.font = .systemFont(ofSize: 15, weight: .medium)
        detail.font = .systemFont(ofSize: 12)
        detail.textColor = .secondaryLabelColor
        detail.alignment = .left
        button.bezelStyle = .rounded
        button.target = self
        button.action = #selector(performAction)
        button.keyEquivalent = "\r"
        login.font = .systemFont(ofSize: 12)
        login.target = self
        login.action = #selector(changeLoginItem)
        let column = NSStackView(views: [key, heading, detail, button, login])
        column.orientation = .vertical
        column.alignment = .leading
        column.spacing = 12
        column.setCustomSpacing(16, after: detail)
        column.translatesAutoresizingMaskIntoConstraints = false
        window.contentView!.addSubview(column)
        NSLayoutConstraint.activate([
            column.leadingAnchor.constraint(equalTo: window.contentView!.leadingAnchor, constant: 24),
            column.trailingAnchor.constraint(equalTo: window.contentView!.trailingAnchor, constant: -24),
            column.centerYAnchor.constraint(equalTo: window.contentView!.centerYAnchor),
            detail.widthAnchor.constraint(equalTo: column.widthAnchor)
        ])
    }
    func update(_ state: SetupState) {
        guard self.state != state else { return }
        self.state = state
        heading.stringValue = state.title
        detail.stringValue = state.detail
        button.title = state.action
    }
    func updateLoginItem(enabled: Bool, requiresApproval: Bool) {
        login.state = enabled ? .on : .off
        login.title = requiresApproval ? "로그인 시 자동 실행 · 승인 필요" : "로그인 시 자동 실행"
    }
    @objc private func changeLoginItem() { onLoginChange?(login.state == .on) }
    func show() { window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true) }
    func hide() { window.orderOut(nil) }
    @objc private func performAction() { onAction?() }
}

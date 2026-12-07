import SwiftUI

struct SecureInputQuitButton: View {
    let owner: SecureInputOwner?
    let controller: SecureInputQuitController?

    init(owner: SecureInputOwner?, controller: SecureInputQuitController? = nil) {
        self.owner = owner
        self.controller = controller
    }

    var body: some View {
        if let owner {
            if owner.canRestartPasswordsHelper {
                Button(PasswordsHelper.restartTitle) {
                    SecureInputQuitPresenter.restartPasswordsHelpers(owner, controller: controller)
                }
            }
            if owner.canRequestQuit {
                Button("Thoát ứng dụng…", role: .destructive) {
                    SecureInputQuitPresenter.confirmAndQuit(owner, controller: controller)
                }
            }
        }
    }
}

/// Use an app-level alert so confirmation also works after MenuBarExtra's
/// native menu closes. Its target remains the application the user clicked.
@MainActor
enum SecureInputQuitPresenter {
    private static func systemController() -> SecureInputQuitController {
        SecureInputQuitController(
            secureInputEnabled: { MKBridge.isSecureInputEnabled() },
            currentOwner: { SecureInputOwnerResolver.currentOwner() }
        )
    }

    private static var isRestartingHelper = false

    static func restartPasswordsHelpers(_ owner: SecureInputOwner,
                                        controller: SecureInputQuitController? = nil) {
        guard !isRestartingHelper else { return }
        isRestartingHelper = true
        let controller = controller ?? systemController()
        Task { @MainActor in
            defer { isRestartingHelper = false }
            let outcome = await controller.restartPasswordsHelpers(for: owner)
            NotificationCenter.default.post(name: .mkRefreshInputHealth, object: nil)
            switch outcome {
            case .restarted, .forced, .noLongerBlocked, .unavailable, .notAllowed:
                break
            case .failed:
                showError(String(localized: "MKey không tắt được tiến trình \(PasswordsHelper.executableName). Hãy mở Activity Monitor, tìm tiến trình này và bấm Thoát, hoặc thoát trình duyệt rồi mở lại."),
                          title: String(localized: "Chưa khởi động lại Mật khẩu iCloud"))
            }
        }
    }

    static func confirmAndQuit(_ owner: SecureInputOwner,
                               controller: SecureInputQuitController? = nil) {
        let controller = controller ?? systemController()
        // Let the menu action finish before opening an independent modal alert.
        DispatchQueue.main.async {
            let outcome = controller.confirmAndQuit(owner) { target in
                let alert = NSAlert()
                alert.alertStyle = .warning
                alert.messageText = String(localized: "Thoát “\(target.name)”?")
                alert.informativeText = String(localized: "Hãy lưu công việc trong ứng dụng này trước khi tiếp tục để tránh mất dữ liệu chưa lưu.\n\nMKey sẽ yêu cầu ứng dụng thoát. Nếu ứng dụng hỏi lưu dữ liệu, hãy xử lý hộp thoại đó trước khi đóng.")
                let cancel = alert.addButton(withTitle: String(localized: "Hủy"))
                let quit = alert.addButton(withTitle: String(localized: "Thoát ứng dụng"))
                quit.keyEquivalent = ""
                quit.hasDestructiveAction = true
                alert.window.defaultButtonCell = cancel.cell as? NSButtonCell
                cancel.keyEquivalent = "\u{1b}"
                NSApp.activate()
                return alert.runModal() == .alertSecondButtonReturn
            }
            switch outcome {
            case .cancelled, .requested, .noLongerBlocked:
                break
            case .ownerChanged:
                showError(String(localized: "Ứng dụng giữ Secure Input đã thay đổi. MKey chưa gửi yêu cầu thoát. Hãy kiểm tra lại tên ứng dụng trong thông báo."))
            case .notAllowed:
                showError(String(localized: "MKey không hỗ trợ yêu cầu thoát tiến trình này. Hãy làm theo hướng dẫn trong thông báo Secure Input."))
            case .unavailable:
                showError(String(localized: "Ứng dụng đã thoát, khởi động lại hoặc không còn xác định được. MKey chưa gửi yêu cầu thoát. Hãy kiểm tra lại thông báo Secure Input."))
            case .rejected:
                showError(String(localized: "Chưa gửi được yêu cầu thoát. Hãy lưu công việc và dùng mục Thoát trong menu của ứng dụng đó."))
            }
        }
    }

    private static func showError(_ message: String, title: String = String(localized: "Chưa thể thoát ứng dụng")) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: String(localized: "Đóng"))
        NSApp.activate()
        alert.runModal()
    }
}

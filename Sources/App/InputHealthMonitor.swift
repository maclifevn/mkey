import Foundation

enum InputMonitoringStatus: Equatable {
    case ready
    case secureInput
    case needsAccessibility
    case recovering

    var title: String {
        switch self {
        case .ready: return String(localized: "Bộ gõ đã sẵn sàng")
        case .secureInput: return String(localized: "Secure Input đang chặn bộ gõ")
        case .needsAccessibility: return String(localized: "MKey cần quyền Trợ năng")
        case .recovering: return String(localized: "Đang khôi phục bộ gõ")
        }
    }

    var detail: String {
        switch self {
        case .ready:
            return String(localized: "MKey đang nhận phím bình thường.")
        case .secureInput:
            return String(localized: "macOS đang bảo vệ việc nhập mật khẩu nên MKey tạm thời không nhận được phím. Hãy rời ô mật khẩu. Nếu vẫn bị chặn sau khi đăng nhập, hãy đóng cửa sổ đăng nhập hoặc thoát rồi mở lại ứng dụng vừa dùng. MKey sẽ tự hoạt động lại khi Secure Input tắt.")
        case .needsAccessibility:
            return String(localized: "Bật quyền Trợ năng cho MKey trong Cài đặt hệ thống để tiếp tục gõ tiếng Việt.")
        case .recovering:
            return String(localized: "MKey đang thử kết nối lại để nhận phím. Nếu tình trạng kéo dài, hãy kiểm tra quyền Trợ năng trong Cài đặt hệ thống.")
        }
    }

    var symbol: String {
        switch self {
        case .ready: return "checkmark.circle"
        case .secureInput: return "lock.fill"
        case .needsAccessibility: return "hand.raised.fill"
        case .recovering: return "arrow.triangle.2.circlepath"
        }
    }

    func title(owner: SecureInputOwner?) -> String {
        guard self == .secureInput, let owner else { return title }
        return String(localized: "Secure Input: \(owner.name)")
    }

    // PIDs are interpolated as strings: localized integers get digit grouping.
    func detail(owner: SecureInputOwner?) -> String {
        guard self == .secureInput, let owner else { return detail }
        if owner.isLoginWindow {
            return String(localized: "Phiên đăng nhập macOS (loginwindow) đang giữ Secure Input. Hãy hoàn tất đăng nhập hoặc mở khóa macOS. Nếu vẫn bị chặn sau khi đã vào màn hình làm việc, hãy lưu công việc rồi đăng xuất và đăng nhập lại. MKey sẽ tự hoạt động lại khi Secure Input tắt.")
        }
        if owner.isPasswordsHelper {
            return String(localized: "Tiến trình nền của tiện ích Mật khẩu iCloud trên trình duyệt (\(PasswordsHelper.executableName), PID \(String(owner.processIdentifier))) đang giữ Secure Input, thường sau khi tự điền mật khẩu. \(Self.passwordsHelperRestartAdvice) MKey sẽ tự hoạt động lại khi Secure Input tắt.")
        }
        if owner.isApplication {
            return String(localized: "macOS báo “\(owner.name)” (PID \(String(owner.processIdentifier))) đang giữ Secure Input nên MKey tạm thời không nhận được phím. Hãy rời ô mật khẩu hoặc đóng cửa sổ đăng nhập của ứng dụng này. \(Self.passwordsHelperHint(owner))Nếu vẫn bị chặn, hãy thoát rồi mở lại “\(owner.name)”. MKey sẽ tự hoạt động lại khi Secure Input tắt.")
        }
        return String(localized: "macOS báo tiến trình “\(owner.name)” (PID \(String(owner.processIdentifier))) đang giữ Secure Input. Hãy hoàn tất hoặc đóng cửa sổ đăng nhập. \(Self.passwordsHelperHint(owner))MKey sẽ tự hoạt động lại khi Secure Input tắt.")
    }

    func bannerDetail(owner: SecureInputOwner?) -> String {
        guard self == .secureInput else { return detail }
        guard let owner else {
            return String(localized: "Hãy rời ô mật khẩu hoặc đóng cửa sổ đăng nhập. MKey sẽ tự hoạt động lại khi Secure Input tắt.")
        }
        if owner.isPasswordsHelper {
            return String(localized: "Tiện ích Mật khẩu iCloud trên trình duyệt vẫn giữ Secure Input sau khi tự điền mật khẩu. \(Self.passwordsHelperRestartAdvice)")
        }
        if owner.isLoginWindow || !owner.isApplication { return detail(owner: owner) }
        return String(localized: "Hãy rời ô mật khẩu hoặc đóng cửa sổ đăng nhập của “\(owner.name)”. \(Self.passwordsHelperHint(owner))Nếu vẫn bị chặn, hãy thoát rồi mở lại ứng dụng này. MKey sẽ tự hoạt động lại khi Secure Input tắt.")
    }

    private static let passwordsHelperRestartAdvice = String(localized: "Bấm “\(PasswordsHelper.restartTitle)” để nhả Secure Input. Trình duyệt sẽ tự mở lại tiện ích khi bạn dùng, có thể hỏi lại mã xác minh.")

    // macOS may name the browser or the frontmost app for a request the
    // background helper made, so suggest the low-cost restart first.
    private static func passwordsHelperHint(_ owner: SecureInputOwner) -> String {
        guard owner.canRestartPasswordsHelper else { return "" }
        return String(localized: "Nếu bạn vừa dùng tiện ích Mật khẩu iCloud trên trình duyệt, hãy thử “\(PasswordsHelper.restartTitle)” trước. ")
    }
}

/// Poll independently of keyboard delivery: Secure Input can stop tap callbacks.
/// Dependencies keep recovery sequencing testable without intercepting real keys.
@MainActor
final class InputHealthMonitor {
    struct Snapshot: Equatable {
        let accessibilityGranted: Bool
        let status: InputMonitoringStatus
        let secureInputOwner: SecureInputOwner?
    }

    private let secureInputEnabled: () -> Bool
    private let accessibilityGranted: () -> Bool
    private let eventTapRunning: () -> Bool
    private let recoverEventTap: () -> Bool
    private let secureInputOwner: () -> SecureInputOwner?
    private let publish: (Snapshot) -> Void
    private var timer: Timer?
    private var isSuspended = false
    private var needsSessionReset = false
    private var lastSnapshot: Snapshot?

    init(secureInputEnabled: @escaping () -> Bool,
         accessibilityGranted: @escaping () -> Bool,
         eventTapRunning: @escaping () -> Bool,
         recoverEventTap: @escaping () -> Bool,
         secureInputOwner: @escaping () -> SecureInputOwner? = { nil },
         publish: @escaping (Snapshot) -> Void) {
        self.secureInputEnabled = secureInputEnabled
        self.accessibilityGranted = accessibilityGranted
        self.eventTapRunning = eventTapRunning
        self.recoverEventTap = recoverEventTap
        self.secureInputOwner = secureInputOwner
        self.publish = publish
    }

    func start() {
        guard timer == nil else { return }
        isSuspended = false
        check()
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
        timer.tolerance = 0.1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        isSuspended = true
        timer?.invalidate()
        timer = nil
    }

    func check() {
        guard !isSuspended else { return }
        let hasAccessibility = accessibilityGranted()
        let status: InputMonitoringStatus
        var owner: SecureInputOwner?
        if secureInputEnabled() {
            // Keys may have been entered without reaching the engine. Reset its
            // composition on recovery even if the tap still reports enabled.
            needsSessionReset = true
            status = .secureInput
            owner = secureInputOwner()
        } else if !hasAccessibility {
            status = .needsAccessibility
        } else if needsSessionReset || !eventTapRunning() {
            if recoverEventTap() {
                needsSessionReset = false
                status = .ready
            } else {
                status = .recovering
            }
        } else {
            status = .ready
        }

        let snapshot = Snapshot(accessibilityGranted: hasAccessibility, status: status, secureInputOwner: owner)
        if snapshot != lastSnapshot {
            lastSnapshot = snapshot
            publish(snapshot)
        }
    }
}

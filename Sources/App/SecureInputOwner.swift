import AppKit
import IOKit

struct SecureInputOwner: Equatable {
    let processIdentifier: pid_t
    let name: String
    let isApplication: Bool
    let isLoginWindow: Bool
    /// iCloud Passwords browser helpers running while Secure Input is on. The
    /// owner may be one of them, or macOS may report the browser or another
    /// frontmost app for a request this background helper made.
    let passwordsHelpers: [PasswordsHelperProcess]

    init(processIdentifier: pid_t, name: String, isApplication: Bool, isLoginWindow: Bool,
         passwordsHelpers: [PasswordsHelperProcess] = []) {
        self.processIdentifier = processIdentifier
        self.name = name
        self.isApplication = isApplication
        self.isLoginWindow = isLoginWindow
        self.passwordsHelpers = passwordsHelpers
    }

    var isPasswordsHelper: Bool {
        passwordsHelpers.contains { $0.processIdentifier == processIdentifier }
    }

    var canRestartPasswordsHelper: Bool { !isLoginWindow && !passwordsHelpers.isEmpty }

    /// Same reported holder, ignoring helpers that start or stop meanwhile.
    func isSameHolder(_ other: SecureInputOwner) -> Bool {
        processIdentifier == other.processIdentifier && name == other.name &&
            isApplication == other.isApplication && isLoginWindow == other.isLoginWindow
    }

    var canRequestQuit: Bool {
        isApplication && !isLoginWindow && !isPasswordsHelper &&
            processIdentifier > 0 && processIdentifier != getpid()
    }

    var hasSecureInputActions: Bool { canRestartPasswordsHelper || canRequestQuit }
}

/// One run of Apple's iCloud Passwords browser helper. The start time keeps a
/// recycled PID from being mistaken for the helper the user chose to restart.
struct PasswordsHelperProcess: Equatable {
    let processIdentifier: pid_t
    let startTime: UInt64
}

/// The iCloud Passwords extension in Chrome, Edge, Brave or Firefox reaches
/// Keychain through this background helper, which the browser starts as a
/// native messaging host. It can keep Secure Input on after autofilling a
/// password. Ending it releases Secure Input, and the browser starts a new one
/// the next time the extension is used.
enum PasswordsHelper {
    static let displayName = String(localized: "Mật khẩu iCloud (tiện ích trình duyệt)")
    static let restartTitle = String(localized: "Khởi động lại Mật khẩu iCloud")
    static let executableName = "PasswordManagerBrowserExtensionHelper"

    /// The helper ships in the system's app cryptex. The path may be reported
    /// through /System/Cryptexes or /System/Volumes/Preboot/Cryptexes.
    static func isHelperExecutable(_ path: String) -> Bool {
        path.hasPrefix("/System/") &&
            path.hasSuffix("/\(executableName).app/Contents/MacOS/\(executableName)")
    }

    static func running() -> [PasswordsHelperProcess] {
        let uid = getuid()
        let capacity = proc_listpids(UInt32(PROC_UID_ONLY), UInt32(uid), nil, 0)
        guard capacity > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(capacity) / MemoryLayout<pid_t>.stride + 32)
        let bytes = pids.withUnsafeMutableBytes { buffer in
            proc_listpids(UInt32(PROC_UID_ONLY), UInt32(uid), buffer.baseAddress, Int32(buffer.count))
        }
        guard bytes > 0 else { return [] }
        return pids.prefix(Int(bytes) / MemoryLayout<pid_t>.stride)
            .compactMap(process(for:))
            .sorted { $0.processIdentifier < $1.processIdentifier }
    }

    /// The helper running as `pid` for this user, or nil for any other process.
    static func process(for pid: pid_t) -> PasswordsHelperProcess? {
        guard pid > 0, pid != getpid() else { return nil }
        // proc_name is cut to 32 characters; the path check below is exact.
        var name = [CChar](repeating: 0, count: 64)
        guard name.withUnsafeMutableBytes({ proc_name(pid, $0.baseAddress, UInt32($0.count)) }) > 0 else { return nil }
        let shortName = String(cString: name)
        guard shortName.count >= 16, executableName.hasPrefix(shortName) else { return nil }
        var path = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        guard path.withUnsafeMutableBytes({ proc_pidpath(pid, $0.baseAddress, UInt32($0.count)) }) > 0,
              isHelperExecutable(String(cString: path)) else { return nil }
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size,
              info.pbi_uid == getuid() else { return nil }
        return PasswordsHelperProcess(processIdentifier: pid,
                                      startTime: info.pbi_start_tvsec * 1_000_000 + info.pbi_start_tvusec)
    }

    static func isRunning(_ helper: PasswordsHelperProcess) -> Bool {
        process(for: helper.processIdentifier) == helper
    }

    /// Signals only the same helper run that was found earlier.
    static func send(_ signal: Int32, to helper: PasswordsHelperProcess) -> Bool {
        guard isRunning(helper) else { return false }
        return kill(helper.processIdentifier, signal) == 0
    }
}

@MainActor
enum SecureInputOwnerResolver {
    static func currentOwner() -> SecureInputOwner? {
        let root = IORegistryGetRootEntry(kIOMainPortDefault)
        guard root != 0 else { return nil }
        defer { IOObjectRelease(root) }
        let users = IORegistryEntryCreateCFProperty(root, "IOConsoleUsers" as CFString,
                                                   kCFAllocatorDefault, 0)?.takeRetainedValue()
        guard let pid = processIdentifier(in: users, currentUserID: getuid()) else { return nil }
        return owner(for: pid)
    }

    // These diagnostic registry keys may be absent or change between macOS
    // versions. Only accept one active console session belonging to this user;
    // never substitute the frontmost app or a different user's session.
    static func processIdentifier(in consoleUsers: Any?, currentUserID: uid_t) -> pid_t? {
        guard let users = consoleUsers as? [[String: Any]] else { return nil }
        let sessions = users.filter { session in
            guard integer(session["kCGSSessionUserIDKey"]) == Int64(currentUserID),
                  let onConsole = session["kCGSSessionOnConsoleKey"] as? NSNumber,
                  CFGetTypeID(onConsole) == CFBooleanGetTypeID() else { return false }
            return onConsole.boolValue
        }
        guard sessions.count == 1,
              let pid = integer(sessions[0]["kCGSSessionSecureInputPID"]),
              pid > 0, pid <= Int64(Int32.max) else { return nil }
        return pid_t(pid)
    }

    private static func integer(_ value: Any?) -> Int64? {
        guard let number = value as? NSNumber,
              CFGetTypeID(number) != CFBooleanGetTypeID(),
              number.doubleValue.isFinite,
              number.doubleValue == Double(number.int64Value) else { return nil }
        return number.int64Value
    }

    static func owner(for pid: pid_t,
                      passwordsHelpers: () -> [PasswordsHelperProcess] = PasswordsHelper.running) -> SecureInputOwner? {
        // MKey never requests Secure Input. Diagnostic state can attribute a
        // background request to the foreground process; do not blame MKey itself.
        guard pid > 0, pid != getpid() else { return nil }
        let app = NSRunningApplication(processIdentifier: pid)
        guard app?.isTerminated != true else { return nil }
        var buffer = [CChar](repeating: 0, count: 1024)
        let length = buffer.withUnsafeMutableBytes { bytes in
            proc_name(pid, bytes.baseAddress, UInt32(bytes.count))
        }
        let processName = length > 0 ? String(cString: buffer) : nil
        let isLoginWindow = app?.bundleIdentifier == "com.apple.loginwindow" || processName == "loginwindow"
        let helpers = isLoginWindow ? [] : passwordsHelpers()
        if helpers.contains(where: { $0.processIdentifier == pid }) {
            return SecureInputOwner(processIdentifier: pid, name: PasswordsHelper.displayName,
                                    isApplication: false, isLoginWindow: false, passwordsHelpers: helpers)
        }
        let name = (app?.localizedName ?? processName)?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let name, !name.isEmpty else { return nil }
        return SecureInputOwner(processIdentifier: pid,
                                name: isLoginWindow ? String(localized: "Đăng nhập macOS (loginwindow)") : name,
                                isApplication: app != nil && app?.activationPolicy != .prohibited,
                                isLoginWindow: isLoginWindow,
                                passwordsHelpers: helpers)
    }
}

import AppKit

/// A normal quit request, with confirmation and process identity checked again
/// after the dialog. Retain the original NSRunningApplication instead of using a
/// raw PID to terminate a potentially different process.
@MainActor
final class SecureInputQuitController {
    struct ApplicationIdentity: Equatable {
        let processIdentifier: pid_t
        let bundleIdentifier: String
        let launchDate: Date?
        let instance: AnyHashable
    }

    struct Application {
        let identity: ApplicationIdentity
        let isTerminated: () -> Bool
        let requestQuit: () -> Bool
    }

    enum Outcome: Equatable {
        case cancelled
        case requested
        case noLongerBlocked
        case ownerChanged
        case notAllowed
        case unavailable
        case rejected
    }

    /// System access for restarting the iCloud Passwords browser helper.
    struct HelperControl {
        let isRunning: (PasswordsHelperProcess) -> Bool
        let send: (Int32, PasswordsHelperProcess) -> Bool
        let sleep: (UInt64) async -> Void

        static let system = HelperControl(
            isRunning: PasswordsHelper.isRunning,
            send: PasswordsHelper.send,
            sleep: { try? await Task.sleep(nanoseconds: $0) }
        )
    }

    enum RestartOutcome: Equatable {
        case restarted
        case forced
        case noLongerBlocked
        case notAllowed
        case unavailable
        case failed
    }

    private let secureInputEnabled: () -> Bool
    private let currentOwner: () -> SecureInputOwner?
    private let application: (pid_t) -> Application?
    private let helpers: HelperControl

    init(secureInputEnabled: @escaping () -> Bool,
         currentOwner: @escaping () -> SecureInputOwner?,
         application: ((pid_t) -> Application?)? = nil,
         helpers: HelperControl = .system) {
        self.secureInputEnabled = secureInputEnabled
        self.currentOwner = currentOwner
        self.application = application ?? Self.runningApplication
        self.helpers = helpers
    }

    /// The helper holds no documents and the browser starts it again on demand,
    /// so no confirmation is needed. Only the helper runs found with the owner are
    /// targeted, verified by PID and start time; a stale owner snapshot can at
    /// worst restart a helper that was not blocking. Ask it to exit first; force
    /// it only if it is still running and Secure Input is still on after a wait.
    func restartPasswordsHelpers(for owner: SecureInputOwner,
                                 attempts: Int = 20,
                                 interval: UInt64 = 100_000_000) async -> RestartOutcome {
        guard owner.canRestartPasswordsHelper else { return .notAllowed }
        guard secureInputEnabled() else { return .noLongerBlocked }
        let targets = owner.passwordsHelpers.filter(helpers.isRunning)
        guard !targets.isEmpty else { return .unavailable }

        var signalled = false
        for helper in targets where helpers.send(SIGTERM, helper) { signalled = true }
        guard signalled else { return .failed }

        for _ in 0..<attempts {
            if !targets.contains(where: helpers.isRunning) { return .restarted }
            await helpers.sleep(interval)
        }
        let remaining = targets.filter(helpers.isRunning)
        guard !remaining.isEmpty else { return .restarted }
        guard secureInputEnabled() else { return .noLongerBlocked }

        var forced = false
        for helper in remaining where helpers.send(SIGKILL, helper) { forced = true }
        return forced ? .forced : .failed
    }

    func confirmAndQuit(_ owner: SecureInputOwner,
                        confirm: (SecureInputOwner) -> Bool) -> Outcome {
        guard owner.canRequestQuit else { return .notAllowed }
        guard secureInputEnabled() else { return .noLongerBlocked }
        guard currentOwner()?.isSameHolder(owner) == true else { return .ownerChanged }
        guard let original = application(owner.processIdentifier), !original.isTerminated() else { return .unavailable }
        guard isAllowed(original.identity, owner: owner) else { return .notAllowed }
        guard confirm(owner) else { return .cancelled }

        guard secureInputEnabled() else { return .noLongerBlocked }
        guard currentOwner()?.isSameHolder(owner) == true else { return .ownerChanged }
        guard !original.isTerminated(),
              let live = application(owner.processIdentifier), !live.isTerminated(),
              live.identity == original.identity else { return .unavailable }

        return original.requestQuit() ? .requested : .rejected
    }

    private func isAllowed(_ identity: ApplicationIdentity, owner: SecureInputOwner) -> Bool {
        identity.processIdentifier == owner.processIdentifier &&
            !identity.bundleIdentifier.isEmpty &&
            identity.bundleIdentifier != "vn.mkey.app" &&
            identity.bundleIdentifier != "com.apple.loginwindow"
    }

    static func runningApplication(_ pid: pid_t) -> Application? {
        guard pid > 0, pid != getpid(),
              let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated,
              app.activationPolicy != .prohibited,
              let bundleIdentifier = app.bundleIdentifier else { return nil }
        let identity = ApplicationIdentity(processIdentifier: pid, bundleIdentifier: bundleIdentifier,
                                           launchDate: app.launchDate, instance: AnyHashable(app))
        return Application(identity: identity, isTerminated: { app.isTerminated }, requestQuit: { app.terminate() })
    }
}

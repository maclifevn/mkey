import Foundation

@MainActor
private final class Fixture {
    let expected = SecureInputOwner(processIdentifier: getpid() + 1000, name: "Test editor", isApplication: true, isLoginWindow: false)
    var secure = true
    var owner: SecureInputOwner?
    var identity: SecureInputQuitController.ApplicationIdentity
    var unavailable = false
    var terminated = false
    var liveTerminated = false
    var acceptsQuit = true
    var confirmations = 0
    var resolutions = 0
    var originalQuits = 0
    var replacementQuits = 0

    init() {
        owner = expected
        identity = .init(processIdentifier: expected.processIdentifier, bundleIdentifier: "test.editor",
                         launchDate: Date(timeIntervalSince1970: 100), instance: UUID())
    }

    lazy var controller = SecureInputQuitController(
        secureInputEnabled: { self.secure }, currentOwner: { self.owner },
        application: { _ in
            self.resolutions += 1
            guard !self.unavailable else { return nil }
            let original = self.resolutions == 1
            return .init(identity: self.identity,
                         isTerminated: { self.terminated || (!original && self.liveTerminated) },
                         requestQuit: {
                             if original { self.originalQuits += 1 } else { self.replacementQuits += 1 }
                             return self.acceptsQuit
                         })
        }
    )

    func run(_ confirm: () -> Bool = { true }) -> SecureInputQuitController.Outcome {
        controller.confirmAndQuit(expected) { target in
            precondition(target == expected, "confirmation must name the clicked application")
            confirmations += 1
            return confirm()
        }
    }
}

/// Fake helper processes: records signals and lets each test decide which
/// signal ends a helper. Never touches real processes.
@MainActor
private final class HelperFixture {
    let helper = PasswordsHelperProcess(processIdentifier: 4321, startTime: 1_000)
    let second = PasswordsHelperProcess(processIdentifier: 4322, startTime: 2_000)
    lazy var owner = SecureInputOwner(processIdentifier: helper.processIdentifier, name: PasswordsHelper.displayName,
                                      isApplication: false, isLoginWindow: false, passwordsHelpers: [helper])
    var secure = true
    var running: [PasswordsHelperProcess]
    var exitsOn: Set<Int32> = [SIGTERM, SIGKILL]
    var signalWorks = true
    var signals: [(Int32, pid_t)] = []
    var sleeps = 0
    var onSleep: () -> Void = {}

    init() { running = [helper, second] }

    lazy var controller = SecureInputQuitController(
        secureInputEnabled: { self.secure }, currentOwner: { nil },
        application: { _ in nil },
        helpers: .init(
            isRunning: { self.running.contains($0) },
            send: { signal, target in
                guard self.signalWorks, self.running.contains(target) else { return false }
                self.signals.append((signal, target.processIdentifier))
                if self.exitsOn.contains(signal) { self.running.removeAll { $0 == target } }
                return true
            },
            sleep: { _ in self.sleeps += 1; self.onSleep() }
        )
    )

    func run(_ owner: SecureInputOwner? = nil) async -> SecureInputQuitController.RestartOutcome {
        await controller.restartPasswordsHelpers(for: owner ?? self.owner, attempts: 5, interval: 1)
    }

    var sentKill: Bool { signals.contains { $0.0 == SIGKILL } }
}

@main
@MainActor
struct SecureInputQuitControllerTests {
    static func main() async {
        var count = 0
        func check(_ condition: Bool, _ name: String) {
            precondition(condition, name)
            count += 1
        }

        let cancel = Fixture()
        check(cancel.run { false } == .cancelled && cancel.confirmations == 1 && cancel.originalQuits == 0,
              "cancelling never sends a quit request")
        let success = Fixture()
        check(success.run() == .requested && success.confirmations == 1 && success.originalQuits == 1,
              "confirmation sends one normal quit request")
        check(!success.terminated && success.replacementQuits == 0,
              "request acceptance is not treated as exit and uses the retained application")

        let notBlocked = Fixture()
        notBlocked.secure = false
        check(notBlocked.run() == .noLongerBlocked && notBlocked.confirmations == 0 && notBlocked.originalQuits == 0,
              "no action if Secure Input has already ended")
        let stale = Fixture()
        stale.owner = nil
        check(stale.run() == .ownerChanged && stale.confirmations == 0 && stale.originalQuits == 0,
              "stale or missing owner is refused before confirmation")

        for blockedOwner in [
            SecureInputOwner(processIdentifier: getpid(), name: "MKey", isApplication: true, isLoginWindow: false),
            SecureInputOwner(processIdentifier: 123, name: "loginwindow", isApplication: true, isLoginWindow: true),
            SecureInputOwner(processIdentifier: 124, name: "Helper", isApplication: false, isLoginWindow: false)
        ] {
            let fixture = Fixture()
            let result = fixture.controller.confirmAndQuit(blockedOwner) { _ in fixture.confirmations += 1; return true }
            check(result == .notAllowed && fixture.confirmations == 0 && fixture.originalQuits == 0,
                  "self, loginwindow and non-app processes cannot be quit")
        }
        for bundle in ["vn.mkey.app", "com.apple.loginwindow", ""] {
            let fixture = Fixture()
            fixture.identity = .init(processIdentifier: fixture.expected.processIdentifier, bundleIdentifier: bundle,
                                     launchDate: fixture.identity.launchDate, instance: fixture.identity.instance)
            check(fixture.run() == .notAllowed && fixture.confirmations == 0 && fixture.originalQuits == 0,
                  "blocked bundle identity is refused even if owner flags look eligible")
        }
        let missing = Fixture()
        missing.unavailable = true
        check(missing.run() == .unavailable && missing.confirmations == 0, "missing application is refused")
        let exited = Fixture()
        exited.terminated = true
        check(exited.run() == .unavailable && exited.confirmations == 0, "already exited application is refused")

        let released = Fixture()
        check(released.run { released.secure = false; return true } == .noLongerBlocked && released.originalQuits == 0,
              "rechecks Secure Input after confirmation")
        let changed = Fixture()
        check(changed.run {
            changed.owner = SecureInputOwner(processIdentifier: changed.expected.processIdentifier + 1,
                                             name: "Another editor", isApplication: true, isLoginWindow: false)
            return true
        } == .ownerChanged && changed.originalQuits == 0,
              "does not quit the old owner when ownership changes during the dialog")
        let unknown = Fixture()
        check(unknown.run { unknown.owner = nil; return true } == .ownerChanged && unknown.originalQuits == 0,
              "does not quit when ownership becomes unknown during confirmation")
        let exitedDuringDialog = Fixture()
        check(exitedDuringDialog.run { exitedDuringDialog.terminated = true; return true } == .unavailable && exitedDuringDialog.originalQuits == 0,
              "does not quit after the original application exits")
        let missingDuringDialog = Fixture()
        check(missingDuringDialog.run { missingDuringDialog.unavailable = true; return true } == .unavailable && missingDuringDialog.originalQuits == 0,
              "does not quit when the application can no longer be resolved")

        let recycledPID = Fixture()
        check(recycledPID.run {
            let old = recycledPID.identity
            recycledPID.identity = .init(processIdentifier: old.processIdentifier, bundleIdentifier: old.bundleIdentifier,
                                        launchDate: old.launchDate, instance: UUID())
            return true
        } == .unavailable && recycledPID.originalQuits == 0 && recycledPID.replacementQuits == 0,
              "same PID and name cannot redirect the quit to another application instance")
        let relaunched = Fixture()
        check(relaunched.run {
            let old = relaunched.identity
            relaunched.identity = .init(processIdentifier: old.processIdentifier, bundleIdentifier: old.bundleIdentifier,
                                       launchDate: Date(timeIntervalSince1970: 200), instance: old.instance)
            return true
        } == .unavailable && relaunched.originalQuits == 0, "relaunch during confirmation is refused")

        let refused = Fixture()
        refused.acceptsQuit = false
        check(refused.run() == .rejected && refused.originalQuits == 1 && refused.replacementQuits == 0,
              "a rejected request does not retry or escalate")
        check(SecureInputQuitController.runningApplication(0) == nil &&
              SecureInputQuitController.runningApplication(getpid()) == nil,
              "real application resolver refuses invalid PID and MKey itself")

        let helperChanged = Fixture()
        check(helperChanged.run {
            let old = helperChanged.expected
            helperChanged.owner = SecureInputOwner(processIdentifier: old.processIdentifier, name: old.name,
                                                   isApplication: true, isLoginWindow: false,
                                                   passwordsHelpers: [.init(processIdentifier: 99, startTime: 1)])
            return true
        } == .requested && helperChanged.originalQuits == 1,
              "a helper starting during the dialog does not count as an owner change")

        // iCloud Passwords browser helper.
        let helperOwner = HelperFixture().owner
        check(helperOwner.isPasswordsHelper && !helperOwner.canRequestQuit && helperOwner.canRestartPasswordsHelper &&
              helperOwner.hasSecureInputActions,
              "the helper is offered a restart, never the quit-application dialog")
        let helperQuit = Fixture()
        check(helperQuit.controller.confirmAndQuit(helperOwner) { _ in helperQuit.confirmations += 1; return true } == .notAllowed &&
              helperQuit.confirmations == 0, "quit path refuses the helper")
        let browser = SecureInputOwner(processIdentifier: 777, name: "Google Chrome", isApplication: true, isLoginWindow: false,
                                       passwordsHelpers: [HelperFixture().helper])
        check(browser.canRequestQuit && browser.canRestartPasswordsHelper,
              "a browser reported as owner keeps quit and also offers the helper restart")
        let loginWithHelper = SecureInputOwner(processIdentifier: 124, name: "loginwindow", isApplication: false,
                                               isLoginWindow: true, passwordsHelpers: [HelperFixture().helper])
        check(!loginWithHelper.canRestartPasswordsHelper && !loginWithHelper.hasSecureInputActions,
              "loginwindow never offers a helper restart")

        let graceful = HelperFixture()
        check(await graceful.run() == .restarted && graceful.signals.count == 1 && graceful.signals[0] == (SIGTERM, 4321) &&
              !graceful.sentKill && graceful.running == [graceful.second],
              "SIGTERM first; only the owner's helper is signalled")
        let stubborn = HelperFixture()
        stubborn.exitsOn = [SIGKILL]
        check(await stubborn.run() == .forced && stubborn.sleeps == 5 &&
              stubborn.signals.map(\.0) == [SIGTERM, SIGKILL] && stubborn.running == [stubborn.second],
              "force quit only after the grace period")
        let releases = HelperFixture()
        releases.exitsOn = []
        releases.onSleep = { releases.secure = false }
        check(await releases.run() == .noLongerBlocked && !releases.sentKill && releases.running.contains(releases.helper),
              "no force quit once Secure Input is released")
        let exitsLater = HelperFixture()
        exitsLater.exitsOn = []
        exitsLater.onSleep = { if exitsLater.sleeps == 2 { exitsLater.running.removeAll { $0 == exitsLater.helper } } }
        check(await exitsLater.run() == .restarted && exitsLater.sleeps == 2 && !exitsLater.sentKill,
              "stops waiting as soon as the helper exits")
        let unsignalled = HelperFixture()
        unsignalled.signalWorks = false
        check(await unsignalled.run() == .failed && unsignalled.sleeps == 0, "reports a signal that could not be sent")
        let noKill = HelperFixture()
        noKill.exitsOn = []
        noKill.onSleep = { noKill.signalWorks = noKill.sleeps < 5 }
        check(await noKill.run() == .failed, "reports a force quit that could not be sent")
        let off = HelperFixture()
        off.secure = false
        check(await off.run() == .noLongerBlocked && off.signals.isEmpty, "nothing to do once Secure Input is off")
        let gone = HelperFixture()
        gone.running = [gone.second]
        check(await gone.run() == .unavailable && gone.signals.isEmpty, "an already exited helper is not signalled")
        let reused = HelperFixture()
        reused.running = [PasswordsHelperProcess(processIdentifier: reused.helper.processIdentifier, startTime: 9_999)]
        check(await reused.run() == .unavailable && reused.signals.isEmpty,
              "a recycled PID with a different start time is never signalled")
        let none = HelperFixture()
        check(await none.run(SecureInputOwner(processIdentifier: 777, name: "Notes", isApplication: true, isLoginWindow: false)) == .notAllowed &&
              none.signals.isEmpty, "no restart without a detected helper")
        let both = HelperFixture()
        let twoHelpers = SecureInputOwner(processIdentifier: 777, name: "Google Chrome", isApplication: true,
                                          isLoginWindow: false, passwordsHelpers: [both.helper, both.second])
        check(await both.run(twoHelpers) == .restarted && both.running.isEmpty && both.signals.count == 2,
              "every detected helper is restarted")
        print("PASS: \(count) confirmed quit checks")
    }
}

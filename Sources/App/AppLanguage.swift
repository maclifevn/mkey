//
//  AppLanguage.swift
//  mkey
//
//  Interface language. MKey is always Vietnamese, whatever the macOS
//  language; English is an opt-in stored as MKey's own `AppleLanguages`
//  preference (the one System Settings › General › Language & Region ›
//  Applications also sets), so it takes effect on the next launch.
//

import AppKit

enum AppLanguage: String, CaseIterable, Identifiable {
    case vietnamese = "vi"
    case english = "en"

    var id: String { rawValue }

    private static let preferenceKey = "AppleLanguages"

    /// The localization this process loaded at launch.
    static let active: String = Bundle.main.preferredLocalizations.first ?? "vi"

    /// English only when chosen for MKey, in MKey or in System Settings.
    static var current: AppLanguage {
        guard let bundleID = Bundle.main.bundleIdentifier,
              let first = (UserDefaults.standard.persistentDomain(forName: bundleID)?[preferenceKey] as? [String])?.first,
              first.hasPrefix("en") else { return .vietnamese }
        return .english
    }

    static func save(_ language: AppLanguage) {
        if language == .english {
            UserDefaults.standard.set([language.rawValue], forKey: preferenceKey)
        } else {
            UserDefaults.standard.removeObject(forKey: preferenceKey)
        }
    }

    /// Use Vietnamese unless English was chosen. Must run before anything
    /// resolves a localization: a process picks one once, at first use. The
    /// override lives in the volatile argument domain, so nothing is written
    /// and an explicit `-AppleLanguages` launch argument still wins.
    static func applyAtLaunch() {
        guard current != .english else { return }
        let defaults = UserDefaults.standard
        var arguments = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        guard arguments[preferenceKey] == nil else { return }
        arguments[preferenceKey] = [AppLanguage.vietnamese.rawValue]
        defaults.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)
    }

    static let showSettingsArgument = "--show-settings"

    /// Quit and reopen MKey on its settings window. The helper waits for this
    /// process to exit first so two event taps never run at the same time.
    /// LaunchServices can still list the old instance for a moment after that,
    /// and `open` then fails with -600, so it is retried for a few seconds.
    @MainActor
    static func relaunch() {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = [
            "-c",
            """
            while /bin/kill -0 "$1" 2>/dev/null; do /bin/sleep 0.2; done
            for _ in 1 2 3 4 5 6 7 8 9 10; do /usr/bin/open "$0" --args "$2" && exit 0; /bin/sleep 0.3; done
            """,
            Bundle.main.bundlePath, String(getpid()), showSettingsArgument,
        ]
        do {
            try task.run()
        } catch {
            NSLog("mkey: cannot relaunch: \(error)")
            return
        }
        NSApp.terminate(nil)
    }
}

# Input health checks

Run `python3 tests/run-input-health-tests.py` on macOS. It compiles the production
monitor and bridge in a temporary directory. The bridge tests substitute only
CoreGraphics tap operations and the Secure Input query; CoreFoundation port and
run-loop source validity/lifetime remain real. They do not monitor or synthesize
keyboard input or change the system Secure Input state.

Coverage includes blocked startup, an enabled tap during Secure Input, recovery
after release, delayed Accessibility permission, failed recovery/retry, invalid
ports, sleep/wake, repeated registration and preservation of the smart-switch
setting. Ready-state polling must never clear an in-progress composition.
The real hook reset is also checked against a partially composed word and held
modifier flags; it must preserve clipboard suspension and typing settings.

Owner checks cover missing/malformed PID data, other users, background sessions,
ambiguous sessions, owner changes while blocked, and clearing stale names on
release or lookup failure. The owner query runs only while Secure Input is on.
MKey never requests Secure Input, so a registry entry pointing to MKey itself is
treated as unknown. AX button presses can invoke the fixture while backgrounded;
the fixture now waits for activation before enabling Secure Input so the OS can
attribute the request to the intended process.

Confirmed-quit checks use fake application handles and never close real user
applications. They cover cancellation, ownership changing while the dialog is
open, Secure Input ending, process exit/relaunch and PID reuse. A successful
request is not assumed to mean the application has exited. Only normal quit
requests are sent; loginwindow, MKey and non-application processes are excluded.

The iCloud Passwords browser helper (`PasswordManagerBrowserExtensionHelper`,
started by Chrome, Edge, Brave or Firefox as a native messaging host) can keep
Secure Input on after autofill. While Secure Input is on, MKey lists running
helpers for this user by name, exact `/System/…` bundle path and start time.
macOS may report the browser or the frontmost app instead of this background
helper, so **Khởi động lại Mật khẩu iCloud** is offered whenever a helper runs
(never for loginwindow). It needs no confirmation: SIGTERM first, then SIGKILL
only if the same helper run is still alive and Secure Input is still on after
about two seconds. The browser starts a new helper when the extension is next
used. Restart checks use fake helper lists and signals; they cover PID reuse,
early exit, Secure Input ending during the wait and failed signals. macOS kills
the helper when it is started outside a browser, so the end-to-end check needs
Chrome with the extension: autofill a password, confirm MKey names
“Mật khẩu iCloud”, click the button, then confirm Secure Input ends and the
extension still fills passwords afterwards.

`SecureInputQuitPreview.swift` can be built as a separate test app with
`SecureInputOwner.swift`, `SecureInputQuitController.swift` and the production
`Views/SecureInputQuitButton.swift`. Put the isolated fixture's PID in the
preview's `FixturePID` Info.plist key. The preview checks its bundle identifier
before exposing the button. Verify **Hủy** and Escape dismiss the dialog while
leaving the fixture running; Return must never confirm a quit. Clicking
**Thoát ứng dụng** sends a normal quit request. No system Secure Input request
is needed for this test.

For UI QA, compile `tests/SecureInputFixture.swift` as a separate AppKit test app:

```sh
xcrun swiftc -parse-as-library tests/SecureInputFixture.swift \
  -o /path/to/Fixture.app/Contents/MacOS/Fixture
```

Give the fixture its own bundle identifier and executable entry in Info.plist.
It deliberately retains **its own** Secure Input request while backgrounded to
reproduce a stuck login window; it releases the request after 30 seconds or on
exit. The fixture is excluded from the shipping app.

1. Run MKey and the fixture. Click **Enable for 30 seconds**.
2. Confirm MKey shows a lock in the menu bar, a Secure Input message in its menu
   and settings naming **MKey Secure Input Test**, and guidance for closing its
   password/login window. If the diagnostic registry does not expose an owner,
   MKey must show the generic guidance rather than guess the foreground app.
3. Click **Release Secure Input**. Confirm MKey returns to **Bộ gõ đã sẵn sàng**
   without relaunching and the lock/banner disappear.
4. Repeat with the fixture active before starting MKey. Saved macros and typing
   settings must still load; releasing the fixture must start the tap.
5. Use physical keys in TextEdit/browser to check `tieengs vieetj` → `tiếng việt`
   after release, plus a saved macro. Do not count pasted or automated synthetic
   text as verification of the physical keyboard event tap.

The production app only queries `IsSecureEventInputEnabled`; it does not call
`EnableSecureEventInput` or `DisableSecureEventInput`.

// Test-only preview of the production button/dialog. The target is an isolated
// fixture app supplied in this preview's Info.plist, never a user's editor.
import SwiftUI

// The preview injects its own controller; the system-query default is unused.
enum MKBridge {
    static func isSecureInputEnabled() -> Bool { false }
}

extension Notification.Name {
    static let mkRefreshInputHealth = Notification.Name("MKRefreshInputHealth")
}

@MainActor
final class QuitPreviewDelegate: NSObject, NSApplicationDelegate {
    private var window: NSWindow!

    func applicationDidFinishLaunching(_ notification: Notification) {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 180),
                          styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "MKey Quit Confirmation Test"
        if let number = Bundle.main.object(forInfoDictionaryKey: "FixturePID") as? NSNumber,
           let owner = SecureInputOwnerResolver.owner(for: number.int32Value),
           NSRunningApplication(processIdentifier: number.int32Value)?.bundleIdentifier == "vn.mkey.secure-input-fixture" {
            let controller = SecureInputQuitController(
                secureInputEnabled: { SecureInputOwnerResolver.owner(for: owner.processIdentifier) != nil },
                currentOwner: { SecureInputOwnerResolver.owner(for: owner.processIdentifier) }
            )
            window.contentView = NSHostingView(rootView:
                VStack(alignment: .leading, spacing: 14) {
                    Text("Ứng dụng thử: \(owner.name)").font(.headline)
                    Text("Hủy phải giữ ứng dụng thử mở. Xác nhận chỉ yêu cầu ứng dụng thử thoát.")
                        .font(.footnote)
                    SecureInputQuitButton(owner: owner, controller: controller)
                }.padding(20).frame(maxWidth: .infinity, maxHeight: .infinity)
            )
        } else {
            window.contentView = NSHostingView(rootView: Text("Fixture chưa chạy hoặc PID không hợp lệ.").padding())
        }
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
struct QuitPreviewMain {
    @MainActor static func main() {
        let app = NSApplication.shared
        let delegate = QuitPreviewDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        app.run()
        withExtendedLifetime(delegate) {}
    }
}

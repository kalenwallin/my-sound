import ServiceManagement
import SwiftUI

@main
struct MySoundApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        MenuBarExtra {
            Panel(mixer: delegate.mixer, openWindow: delegate.showWindow)
        } label: {
            Image(systemName: "slider.vertical.3").accessibilityLabel("MySound")
        }
        .menuBarExtraStyle(.window)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let mixer = Mixer()
    private var window: NSWindow?

    func applicationDidFinishLaunching(_: Notification) {
        // Register once so turning it off in System Settings sticks.
        if !UserDefaults.standard.bool(forKey: "loginItem") {
            do {
                try SMAppService.mainApp.register()
                UserDefaults.standard.set(true, forKey: "loginItem")
            } catch { NSLog("Login item: \(error)") }
        }
        let event = NSAppleEventManager.shared().currentAppleEvent
        let atLogin = event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
        if !atLogin { showWindow() }
    }

    func applicationShouldHandleReopen(_: NSApplication, hasVisibleWindows _: Bool) -> Bool {
        showWindow()
        return false
    }

    func applicationWillTerminate(_: Notification) { mixer.quit() }

    func showWindow() {
        if window == nil {
            let new = NSWindow(contentViewController: NSHostingController(rootView: Panel(mixer: mixer)))
            new.title = "MySound"
            new.styleMask = [.titled, .closable, .miniaturizable]
            new.isReleasedWhenClosed = false
            new.delegate = self
            new.center()
            new.setFrameAutosaveName("main")
            window = new
        }
        // In the Dock and app switcher only while the window is open.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_: Notification) {
        window = nil
        NSApp.setActivationPolicy(.accessory)
    }
}

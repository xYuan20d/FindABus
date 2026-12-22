import Cocoa
import url_launcher_macos
import FlutterMacOS

// Launch the same Dart entrypoint in a phone-sized, resizable desktop window.
final class PreviewDelegate: FlutterAppDelegate {
    private var window: NSWindow?

    override func applicationDidFinishLaunching(_ notification: Notification) {
        let project = FlutterDartProject(precompiledDartBundle: Bundle.main)
        let view = FlutterViewController(project: project)
        let height = min(844, (NSScreen.main?.visibleFrame.height ?? 880) - 56)
        let frame = NSRect(x: 0, y: 0, width: 402, height: height)
        let main = NSWindow(contentRect: frame, styleMask: [.titled, .closable, .miniaturizable, .resizable],
                            backing: .buffered, defer: false)
        main.title = "随行公交"
        main.contentMinSize = NSSize(width: 320, height: 480)
        main.contentViewController = view
        main.setContentSize(frame.size)
        main.center()
        main.isReleasedWhenClosed = false
        window = main
        UrlLauncherPlugin.register(with: view.registrar(forPlugin: "UrlLauncherPlugin"))
        GeolocatorPlugin.register(with: view.registrar(forPlugin: "GeolocatorPlugin"))
        LegacySharedPreferencesPlugin.register(with: view.registrar(forPlugin: "LegacySharedPreferencesPlugin"))
        SharedPreferencesPlugin.register(with: view.registrar(forPlugin: "SharedPreferencesPlugin"))
        main.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        super.applicationDidFinishLaunching(notification)
    }

    override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

let app = NSApplication.shared
let delegate = PreviewDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
let menubar = NSMenu()
func menu(_ title: String, _ items: [(String, Selector, String)]) {
    let item = menubar.addItem(withTitle: title, action: nil, keyEquivalent: "")
    let submenu = NSMenu(title: title)
    for (name, action, shortcut) in items {
        submenu.addItem(withTitle: name, action: action, keyEquivalent: shortcut)
    }
    item.submenu = submenu
}
menu("随行公交", [("关闭窗口", #selector(NSWindow.performClose(_:)), "w"),
              ("退出随行公交", #selector(NSApplication.terminate(_:)), "q")])
menu("编辑", [("剪切", #selector(NSText.cut(_:)), "x"), ("复制", #selector(NSText.copy(_:)), "c"),
            ("粘贴", #selector(NSText.paste(_:)), "v"), ("全选", #selector(NSText.selectAll(_:)), "a")])
app.mainMenu = menubar
app.run()

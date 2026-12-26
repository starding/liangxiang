import AppKit
import ServiceManagement
import SwiftUI

final class Delegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let dock = Dock(), stage = Stage()
    var statusItem: NSStatusItem!
    var pending: DispatchWorkItem?
    var muted: CGPoint?   // 点击之后，指针离开该图标前不再出场
    var demoing = false
    let home = HomeState()
    var window: NSWindow?
    var enabled: Bool {
        get { UserDefaults.standard.object(forKey: "enabled") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "enabled") }
    }

    func applicationDidFinishLaunching(_ n: Notification) {
        Intros.ensureUserFile()
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "theatermask.and.paintbrush", accessibilityDescription: T("亮相", "Liangxiang"))
        let m = NSMenu(); m.delegate = self; statusItem.menu = m

        home.enabled = enabled
        home.openAccess = { [unowned self] in openAccess() }
        home.setEnabled = { [unowned self] in if $0 != enabled { toggle() } }
        home.toggleLogin = { [unowned self] in login() }
        home.play = { [unowned self] in demo() }
        home.edit = { [unowned self] in edit() }
        home.quit = { [unowned self] in quit() }
        // 登录时自动启动不弹窗口；手动打开或缺权限时弹出
        let event = NSAppleEventManager.shared().currentAppleEvent
        let atLogin = event?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
        if !atLogin || !AXIsProcessTrusted() { showHome() }
        dock.onHover = { [weak self] in self?.hover($0) }
        dock.attach()
        Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.dock.attach()
            let t = AXIsProcessTrusted()
            if t != self.home.trusted { self.home.trusted = t; if t { self.showHome() } }
        }
        Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in self?.checkPointer() }
        NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            self?.pending?.cancel(); self?.muted = NSEvent.mouseLocation; self?.stage.hide()
        }
    }

    func applicationShouldHandleReopen(_ a: NSApplication, hasVisibleWindows: Bool) -> Bool { showHome(); return false }

    @objc func showHome() {
        home.trusted = AXIsProcessTrusted()
        home.login = SMAppService.mainApp.status == .enabled
        if window == nil {
            let c = NSHostingController(rootView: Home(s: home)); c.sizingOptions = [.preferredContentSize]
            let w = NSWindow(contentViewController: c)
            w.title = T("亮相", "Liangxiang"); w.styleMask = [.titled, .closable]; w.isReleasedWhenClosed = false
            window = w
        }
        if window?.isVisible != true { window?.center() }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    /// 不需要权限也能看效果：由自己的图标在屏幕底部演一次
    func demo() {
        guard !demoing, let s = window?.screen ?? NSScreen.main else { return }
        demoing = true
        let f = CGRect(x: s.frame.midX - 20, y: s.frame.minY + 5, width: 41, height: 53)
        stage.show(DockItem(element: AXUIElementCreateSystemWide(), title: T("亮相", "Liangxiang"), subrole: "", url: Bundle.main.bundleURL, badge: nil, fixedFrame: f))
        DispatchQueue.main.asyncAfter(deadline: .now() + 7) { [self] in
            demoing = false
            if stage.current?.fixedFrame != nil { stage.hide() }
        }
    }

    func hover(_ item: DockItem?) {
        pending?.cancel()
        guard enabled, let item, !item.subrole.contains("Separator"), !item.title.isEmpty else { if !demoing { stage.hide() }; return }
        if let c = stage.current, CFEqual(c.element, item.element) { return }
        if let p = muted { if item.frame.contains(p) { return }; muted = nil }
        // 已有图标在场时切换更快；首次停留稍等，避免路过就触发
        let w = DispatchWorkItem { [weak self] in
            guard let self, let now = self.dock.selected(), CFEqual(now.element, item.element) else { return }
            self.stage.show(now)
        }
        pending = w
        DispatchQueue.main.asyncAfter(deadline: .now() + (stage.current == nil ? 0.3 : 0.1), execute: w)
    }

    /// Dock 偶尔不发送离开通知，用指针位置兜底
    func checkPointer() {
        let p = NSEvent.mouseLocation
        if let m = muted, hypot(m.x - p.x, m.y - p.y) > 60 { muted = nil }
        if let c = stage.current, c.fixedFrame == nil, !c.frame.insetBy(dx: -6, dy: -12).contains(p) { stage.hide() }
    }

    func menuNeedsUpdate(_ m: NSMenu) {
        m.removeAllItems()
        func add(_ t: String, _ s: Selector, on: Bool = false) {
            let i = NSMenuItem(title: t, action: s, keyEquivalent: ""); i.target = self; i.state = on ? .on : .off; m.addItem(i)
        }
        add(T("打开亮相", "Open Liangxiang"), #selector(showHome))
        if !AXIsProcessTrusted() { add(T("打开辅助功能权限…", "Grant Accessibility Access…"), #selector(openAccess)); m.addItem(.separator()) }
        add(T("启用", "Enabled"), #selector(toggle), on: enabled)
        add(T("登录时打开", "Open at Login"), #selector(login), on: SMAppService.mainApp.status == .enabled)
        add(T("编辑介绍词…", "Edit Lines…"), #selector(edit))
        m.addItem(.separator())
        add(T("退出亮相", "Quit Liangxiang"), #selector(quit))
    }
    @objc func openAccess() {
        // 带提示的查询会把「亮相」登记进系统列表，否则列表里可能没有它
        AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!) }
    @objc func toggle() { enabled.toggle(); home.enabled = enabled; if !enabled { stage.hide() } }
    @objc func login() {
        do { if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() } else { try SMAppService.mainApp.register() } }
        catch { NSAlert(error: error).runModal() }
        home.login = SMAppService.mainApp.status == .enabled
    }
    @objc func edit() {
        Intros.ensureUserFile()
        NSWorkspace.shared.open([Intros.userFile], withApplicationAt: URL(fileURLWithPath: "/System/Applications/TextEdit.app"), configuration: NSWorkspace.OpenConfiguration())
    }
    @objc func quit() { NSApp.terminate(nil) }
}

func savePNG(_ image: CGImage, _ path: String) {
    try! NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
}

let args = CommandLine.arguments
let app = NSApplication.shared
if args.count >= 4, args[1] == "--sheet" {   // 抠图检查表：原图 / 图形 / 空底板
    let apps = Array(args[3...]), s = 110, cols = 7
    let rows = (apps.count + cols - 1) / cols
    let ctx = CGContext(data: nil, width: cols*s, height: rows*s*3, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(CGColor(red: 0.45, green: 0.6, blue: 0.75, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: cols*s, height: rows*s*3))
    for (i, a) in apps.enumerated() {
        let img = NSWorkspace.shared.icon(forFile: a), r = Sculptor.sculpt(img)
        let top = rows*s*3 - (i/cols)*s*3
        for (k, im) in [Sculptor.cgImage(Sculptor.bitmap(img)), r.front, r.emptyTile].enumerated() where im != nil {
            ctx.draw(im!, in: CGRect(x: (i%cols)*s+5, y: top - (k+1)*s + 5, width: s-10, height: s-10))
        }
    }
    savePNG(ctx.makeImage()!, args[2]); exit(0)
}
if args.count >= 4, args[1] == "--play" {   // 不动指针，依次播放并只截自己的窗口：--play 输出目录 应用名…
    let stage = Stage()
    let root = AXUIElementCreateApplication(NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first!.processIdentifier)
    let kids = (Dock.value(root, "AXChildren") as! [AXUIElement]).flatMap { Dock.value($0, "AXChildren") as? [AXUIElement] ?? [] }
    app.setActivationPolicy(.accessory)
    var t = 0.3
    // 应用名后可加 :sleep :alert :busy 指定状态
    for (i, arg) in args[3...].enumerated() {
        let w = arg.split(separator: ":").map(String.init), name = w[0]
        let mood: Mood? = w.count < 2 ? nil : w[1] == "sleep" ? Mood(asleep: true, dusty: true) : w[1] == "alert" ? Mood(alerts: 4) : w[1] == "busy" ? Mood(load: 1.2) : Mood()
        guard let e = kids.first(where: { Dock.value($0, "AXTitle") as? String == name }) else { print("没有 \(name)"); continue }
        var it = Dock.item(e); var f = it.frame; f.origin.y = 5; it.fixedFrame = f
        let at = { (d: Double, b: @escaping () -> Void) in DispatchQueue.main.asyncAfter(deadline: .now() + d, execute: b) }
        let snap = { (n: String) in
            let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            p.arguments = ["-x", "-o", "-l\(stage.windowNumber)", "\(args[2])/\(n).png"]; try? p.run()
        }
        _ = stage.sculpture(for: it)
        at(t) { stage.show(it, mood: mood) }
        for (k, d) in [0.3, 1.05, 1.5, 2.1, 2.7, 5.0].enumerated() { at(t + d) { snap("p\(i)-\(k)") } }
        at(t + 5.4) { stage.hide() }
        t += 5.9
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + t + 0.8) { exit(0) }
    app.run()
}
if args.count == 2, args[1] == "--check" { let d = Dock(); d.attach(); print("辅助功能权限", AXIsProcessTrusted(), "Dock 监听", d.attached); exit(0) }
if #available(macOS 15.0, *), args.count >= 3, args[1] == "--film" {
    app.setActivationPolicy(.accessory)
    let film = Film(args[2]); film.run(); app.run()
}
let delegate = Delegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()

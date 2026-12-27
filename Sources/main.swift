import AppKit
import ServiceManagement
import SwiftUI

final class Delegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let dock = Dock(), stage = Stage()
    var statusItem: NSStatusItem!
    var pending: DispatchWorkItem?
    var muted: CGPoint?   // 点击之后，指针离开该图标前不再出场
    var demoing = false
    var greeted: AXUIElement?   // 这次停留已经打过招呼的图标
    var aiming: AXUIElement?    // 正准备打招呼的图标
    var lastMove = Date.distantPast, lastPoint = CGPoint.zero
    var awake: NSObjectProtocol?
    var played: [String: Date] = [:]    // 每个应用上次完整表演的时间
    /// 停多久才完整表演、演过后歇多久（秒），可以用 defaults write 调
    var dwell: Double { UserDefaults.standard.object(forKey: "dwell") as? Double ?? 1 }
    var rest: Double { UserDefaults.standard.object(forKey: "rest") as? Double ?? 600 }
    var lastSpot = CGPoint.zero    // 上一次核对时的指针位置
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
        awake = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Dock hover")   // 没有窗口时系统会放慢计时器
        Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in self?.checkPointer() }
        NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] e in
            if e.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting(.capsLock) == .option { self?.optionPressed() }
        }
        NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            self?.pending?.cancel(); self?.muted = NSEvent.mouseLocation; self?.stage.hide(now: true)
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

    /// 停下来原位动一下；继续停满 dwell 秒，跳出来完整表演；按 ⌥ 随时可以看
    func hover(_ item: DockItem?) {
        if let item, let g = greeted, CFEqual(g, item.element) { return }    // 这次停留已经打过招呼，别打断正在数的时间
        pending?.cancel()
        guard enabled, let item, !item.subrole.contains("Separator"), !item.title.isEmpty else {
            greeted = nil; aiming = nil
            if !demoing { stage.hide() }
            return
        }
        if let c = stage.current, !CFEqual(c.element, item.element) { stage.hide() }
        if let p = muted { if item.frame.contains(p) { return }; muted = nil }
        aiming = item.element; lastSpot = CGPoint(x: -9999, y: 0)
        let from = NSEvent.mouseLocation
        let w = DispatchWorkItem { [weak self] in self?.greet(item, was: item.frame, from: from) }
        pending = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: w)
    }

    /// 等 Dock 滑到位再开始，否则位置会偏
    private func greet(_ item: DockItem, was: CGRect, from: CGPoint) {
        let now = item.frame
        // 自动隐藏的 Dock 滑出来之前，图标的位置在屏幕外面
        // 鼠标还在走就不算停留，横着划过 Dock 时一个都不惊动
        let p = NSEvent.mouseLocation, walked = hypot(p.x - lastSpot.x, p.y - lastSpot.y); lastSpot = p
        guard walked < 2.5, now == was, NSScreen.screens.contains(where: { $0.frame.contains(now) }) else {
            let w = DispatchWorkItem { [weak self] in self?.greet(item, was: now, from: from) }
            pending = w; DispatchQueue.main.asyncAfter(deadline: .now() + 0.06, execute: w)
            return
        }
        let full = NSEvent.modifierFlags.contains(.option)
        DispatchQueue.global(qos: .userInitiated).async {
            let intro = Intros.make(item)
            DispatchQueue.main.async { [self] in
                guard let a = self.aiming, CFEqual(a, item.element) else { return }
                if item.frame != now { self.greet(item, was: item.frame, from: from); return }   // 准备的这会儿 Dock 又动了，重新等
                self.aiming = nil
                guard self.enabled, let s = self.dock.selected(), CFEqual(s.element, item.element), self.muted == nil else { return }
                if let g = self.greeted, CFEqual(g, item.element) { return }
                self.greeted = item.element
                if full { self.perform(s, intro) } else {
                    self.stage.show(s, mode: .nudge, intro: intro, from: from)
                    self.linger(s, intro, at: NSEvent.mouseLocation, since: Date(), frame: s.frame)
                }
            }
        }
    }

    /// 停够了才完整表演。鼠标在图标上来回逗它时重新计时；同一个应用演过后歇一阵
    private func linger(_ item: DockItem, _ intro: Intro, at spot: CGPoint, since: Date, frame: CGRect) {
        if let last = played[key(item)], -last.timeIntervalSinceNow < rest { return }
        guard stage.canNudge(item) else { return }      // 说不准它长什么样，不主动演
        let w = DispatchWorkItem { [weak self] in
            guard let self, self.enabled, self.muted == nil, self.stage.mode != .full, NSEvent.pressedMouseButtons == 0,
                  let g = self.greeted, CFEqual(g, item.element) else { return }
            let p = NSEvent.mouseLocation, f = item.frame
            guard f.contains(p) else { return }
            if hypot(p.x - spot.x, p.y - spot.y) > 4 { self.linger(item, intro, at: p, since: Date(), frame: f) }
            else if -since.timeIntervalSinceNow < self.dwell || f != frame { self.linger(item, intro, at: spot, since: since, frame: f) }
            else { self.perform(item, intro) }
        }
        pending = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: w)
    }

    private func perform(_ item: DockItem, _ intro: Intro? = nil) {
        played[key(item)] = Date()
        stage.show(item, intro: intro)
    }
    private func key(_ item: DockItem) -> String { item.url?.path ?? item.title }

    /// 已经停在图标上时再按 ⌥，也能看完整表演
    func optionPressed() {
        guard enabled, muted == nil, stage.mode != .full, let s = dock.selected(), s.frame.contains(NSEvent.mouseLocation),
              !s.subrole.contains("Separator"), !s.title.isEmpty else { return }
        pending?.cancel(); greeted = s.element
        perform(s)
    }

    /// Dock 的通知会漏发，也会在它重启后断掉，所以用指针位置兜底：离开了就收场，停在图标上却没动静就补一次
    func checkPointer() {
        let p = NSEvent.mouseLocation
        if p != lastPoint { lastPoint = p; lastMove = Date() }
        if let m = muted, hypot(m.x - p.x, m.y - p.y) > 60 { muted = nil }
        if let c = stage.current, c.fixedFrame == nil, !c.frame.insetBy(dx: -6, dy: -12).contains(p) { stage.hide() }
        guard enabled, lastMove.timeIntervalSinceNow > -1.5 else { return }   // 鼠标不动就不去问 Dock
        if let g = greeted, !Dock.frame(g).insetBy(dx: -6, dy: -12).contains(p) { greeted = nil }
        guard greeted == nil, aiming == nil, dock.frame.contains(p), let s = dock.selected(), s.frame.contains(p) else { return }
        hover(s)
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
        for (k, im) in [Sculptor.cgImage(Sculptor.bitmap(img)), r.front, r.emptyTile].enumerated() {
            ctx.draw(im, in: CGRect(x: (i%cols)*s+5, y: top - (k+1)*s + 5, width: s-10, height: s-10))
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
    // 应用名后可加 :sleep :alert :busy 指定状态，:nudge 看平时的小动作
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
        if w.count > 1, w[1] == "nudge" {
            // 假的鼠标：从左边进来停住，0.7 秒后往右划
            let b = CACurrentMediaTime() + t, fake = { () -> CGPoint in let d = CACurrentMediaTime() - b; return CGPoint(x: f.midX - 4 + 18 * min(max(d - 0.7, 0) / 0.2, 1), y: f.midY) }
            at(t) { stage.show(it, mode: .nudge, from: CGPoint(x: f.minX, y: f.midY), pointer: fake) }
            for (k, d) in [0.08, 0.2, 0.32, 0.6, 0.8, 0.95, 1.4].enumerated() { at(t + d) { snap("p\(i)-\(k)") } }
            at(t + 1.6) { stage.hide() }
            t += 2.1; continue
        }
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
if args.count >= 4, args[1] == "--moves" {   // 检查表：鼠标从左边进来停住，0.9 秒后再往右划过；每个图标几个关键帧
    let apps = Array(args[3...]), s = 88, shots = [3, 9, 15, 21, 30, 50, 58, 64, 72, 110], cols = 3
    let rows = (apps.count + cols - 1) / cols, w = s * (shots.count + 1)
    let ctx = CGContext(data: nil, width: cols * w, height: rows * s, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(CGColor(red: 0.45, green: 0.6, blue: 0.75, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: cols * w, height: rows * s))
    for (i, a) in apps.enumerated() {
        let t = Date(), it = DockItem(element: AXUIElementCreateSystemWide(), title: "", subrole: "", url: URL(fileURLWithPath: a), badge: nil),
            look = Look.source(it), r = Sculptor.sculpt(Look.image(it, look)), made = -t.timeIntervalSinceNow * 1000
        let sp = Spirit(r.puppet, from: SIMD2(-0.4, 0.1)); var draw = 0.0, still = 0
        for f in 1...400 {
            let x = Float(f < 54 ? -0.1 : min(0.4, -0.1 + Float(f - 54) * 0.04))
            sp.step(1/60, pointer: SIMD2(x, 0.1))
            if sp.settled { still = f; if f > 110 { break } }
            let k = shots.firstIndex(of: f); if k == nil && f % 8 != 0 { continue }
            let u = Date(), img = sp.image(); draw = max(draw, -u.timeIntervalSinceNow * 1000)
            if let k { ctx.draw(r.puppet.plain(), in: CGRect(x: (i % cols) * w + k * s, y: (rows - 1 - i / cols) * s, width: s, height: s)); ctx.draw(img, in: CGRect(x: (i % cols) * w + k * s, y: (rows - 1 - i / cols) * s, width: s, height: s)) }
        }
        print(i, URL(fileURLWithPath: a).lastPathComponent, r.move.rawValue, look == .standard ? "" : "\(look)", Int(made), "ms", String(format: "最慢一帧 %.1f ms，停稳 %.1f s", draw, Double(still) / 60))
    }
    savePNG(ctx.makeImage()!, args[2]); exit(0)
}
if args.count >= 4, args[1] == "--rest" {    // 静止时盖上去的那张图，用来和真实 Dock 截图比对：--rest 输出目录 应用路径…
    for (i, a) in args[3...].enumerated() {
        let it = DockItem(element: AXUIElementCreateSystemWide(), title: "", subrole: a == "-" ? "AXTrashDockItem" : "", url: a == "-" ? nil : URL(fileURLWithPath: a), badge: nil)
        let sp = Spirit(Sculptor.sculpt(Look.image(it, Look.source(it))).puppet, from: .zero)
        savePNG(sp.puppet.plain(), "\(args[2])/\(i).png")
    }
    exit(0)
}
let delegate = Delegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()

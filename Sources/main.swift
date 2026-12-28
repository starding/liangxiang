import AppKit
import ServiceManagement
import SwiftUI

final class Delegate: NSObject, NSApplicationDelegate {
    let dock = Dock(), stage = Stage()
    var pending: DispatchWorkItem?
    var muted: CGPoint?   // 点击之后，指针离开该图标前不再出场
    var demoing = false
    var greeted: DockItem?      // 这次停留已经打过招呼的图标
    var aiming: DockItem?       // 正准备打招呼的图标
    var lastMove = Date.distantPast, lastPoint = CGPoint.zero
    var awake: NSObjectProtocol?
    var played: [String: Date] = [:]    // 每个应用上次完整表演的时间
    var unread: [String: Int] = [:]     // 每个应用上次见到的未读条数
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
        stage.onLeave = { [weak self] in self?.hover(nil) }
        dock.attach()
        Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.dock.attach()
            let t = AXIsProcessTrusted()
            if t != self.home.trusted { self.home.trusted = t; if t { self.showHome() } }
        }
        DispatchQueue.global(qos: .utility).async { _ = Painter.shared }     // 第一次要编译着色器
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

    func showHome() {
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
        let item = DockItem(element: AXUIElementCreateSystemWide(), title: T("亮相", "Liangxiang"), subrole: "", url: Bundle.main.bundleURL, badge: nil, fixedFrame: CGRect(x: s.frame.midX - 32, y: s.frame.minY + 5, width: 64, height: 76))
        stage.prepare(item) { [self] intro, cast in
            guard let cast else { demoing = false; return }
            stage.show(item, cast, intro, plate: Sculptor.cgImage(Sculptor.bitmap(Look.image(item, .standard))), pointer: { CGPoint(x: item.frame.midX, y: item.frame.midY) })
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [self] in
                demoing = false
                if stage.current?.fixedFrame != nil { stage.hide() }
            }
        }
    }

    /// 停下来原位动一下；继续停满 dwell 秒，跳出来完整表演；按 ⌥ 随时可以看
    func hover(_ item: DockItem?) {
        if let item, item == greeted { return }    // 这次停留已经打过招呼，别打断正在数的时间
        pending?.cancel()
        guard enabled, let item, item.plays else {
            greeted = nil; aiming = nil
            if !demoing { stage.hide() }
            return
        }
        if let c = stage.current, c != item { stage.hide() }
        if let p = muted { if item.frame.contains(p) { return }; muted = nil }
        aiming = item; lastSpot = CGPoint(x: -9999, y: 0)
        let from = NSEvent.mouseLocation
        let w = DispatchWorkItem { [weak self] in self?.stage.warm(item); self?.greet(item, was: item.frame, from: from) }
        pending = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: w)
    }

    /// 等 Dock 滑到位再开始，否则位置会偏
    private func greet(_ item: DockItem, was: CGRect, from: CGPoint) {
        let now = item.frame
        // 自动隐藏的 Dock 滑出来之前，图标的位置在屏幕外面
        // 鼠标还在走就不算停留，横着划过 Dock 时一个都不惊动
        let p = NSEvent.mouseLocation, walked = hypot(p.x - lastSpot.x, p.y - lastSpot.y); lastSpot = p
        guard walked < 2.5, now == was, !stage.leaving(item), NSScreen.screens.contains(where: { $0.frame.contains(now) }) else {
            let w = DispatchWorkItem { [weak self] in self?.greet(item, was: now, from: from) }
            pending = w; DispatchQueue.main.asyncAfter(deadline: .now() + 0.06, execute: w)
            return
        }
        let full = NSEvent.modifierFlags.contains(.option)
        stage.prepare(item) { [self] intro, cast in
            guard aiming == item else { return }
            if item.frame != now { greet(item, was: item.frame, from: from); return }   // 准备的这会儿 Dock 又动了，重新等
            aiming = nil
            guard enabled, let cast, let s = dock.selected(), s == item, muted == nil, greeted != item else { return }
            greeted = item
            if full { perform(s, intro, cast); return }
            guard Look.known(item) else { return }     // 说不准它长什么样，不主动演
            let count = intro.mood.alerts, news = count - (unread[key(item)] ?? 0); unread[key(item)] = count
            stage.show(s, cast, intro, mode: .nudge, news: max(0, news), from: from)
            linger(s, intro, cast, at: NSEvent.mouseLocation, since: Date(), frame: s.frame)
        }
    }

    /// 停够了才完整表演，快到时先蹲下蓄力。鼠标在图标上来回逗它时重新计时；同一个应用演过后歇一阵
    private func linger(_ item: DockItem, _ intro: Intro, _ cast: Cast, at spot: CGPoint, since: Date, frame: CGRect) {
        if let last = played[key(item)], -last.timeIntervalSinceNow < rest { return }
        let w = DispatchWorkItem { [weak self] in
            guard let self, self.enabled, self.muted == nil, self.stage.mode != .full, NSEvent.pressedMouseButtons == 0, self.greeted == item else { return }
            let p = NSEvent.mouseLocation, f = item.frame
            guard f.contains(p) else { return }
            let moved = hypot(p.x - spot.x, p.y - spot.y) > 4 || f != frame, stayed = moved ? 0 : -since.timeIntervalSinceNow
            self.stage.brace(stayed > self.dwell - 0.3)
            if stayed >= self.dwell { self.perform(item, intro, cast) }
            else { self.linger(item, intro, cast, at: moved ? p : spot, since: moved ? Date() : since, frame: f) }
        }
        pending = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: w)
    }

    private func perform(_ item: DockItem, _ intro: Intro, _ cast: Cast) {
        played[key(item)] = Date()
        if stage.mode == .nudge, stage.current == item { stage.launch() } else { stage.show(item, cast, intro) }
    }
    private func key(_ item: DockItem) -> String { item.url?.path ?? item.title }

    /// 已经停在图标上时再按 ⌥，也能看完整表演
    func optionPressed() {
        guard enabled, muted == nil, stage.mode != .full, let s = dock.selected(), s.plays, s.frame.contains(NSEvent.mouseLocation), !stage.leaving(s) else { return }
        pending?.cancel(); greeted = s; aiming = nil
        if stage.mode == .nudge { played[key(s)] = Date(); stage.launch(); return }
        stage.prepare(s) { [self] intro, cast in
            guard let cast, greeted == s, stage.current == nil, muted == nil else { return }
            perform(s, intro, cast)
        }
    }

    /// Dock 的通知会漏发，也会在它重启后断掉，所以用指针位置兜底：离开了就收场，停在图标上却没动静就补一次
    func checkPointer() {
        let p = NSEvent.mouseLocation
        if p != lastPoint { lastPoint = p; lastMove = Date() }
        if let m = muted, hypot(m.x - p.x, m.y - p.y) > 60 { muted = nil }
        if let c = stage.current, c.fixedFrame == nil, !c.frame.holds(p) { stage.hide() }
        guard enabled, lastMove.timeIntervalSinceNow > -1.5 else { return }   // 鼠标不动就不去问 Dock
        if let g = greeted, !g.frame.holds(p) { greeted = nil }
        guard greeted == nil, aiming == nil, dock.frame.contains(p), let s = dock.selected(), s.frame.contains(p) else { return }
        hover(s)
    }

    func openAccess() {
        // 带提示的查询会把「亮相」登记进系统列表，否则列表里可能没有它
        AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!) }
    func toggle() { enabled.toggle(); home.enabled = enabled; if !enabled { stage.hide() } }
    func login() {
        do { if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() } else { try SMAppService.mainApp.register() } }
        catch { NSAlert(error: error).runModal() }
        home.login = SMAppService.mainApp.status == .enabled
    }
    func edit() {
        Intros.ensureUserFile()
        NSWorkspace.shared.open([Intros.userFile], withApplicationAt: URL(fileURLWithPath: "/System/Applications/TextEdit.app"), configuration: NSWorkspace.OpenConfiguration())
    }
    func quit() { NSApp.terminate(nil) }
}

let app = NSApplication.shared
if CommandLine.arguments.count > 1, CommandLine.arguments[1].hasPrefix("--") { Check.run(CommandLine.arguments) }
let delegate = Delegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()

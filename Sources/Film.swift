import AppKit
import ScreenCaptureKit
import AVFoundation

/// 录制演示视频：--film 输出.mp4
/// 用正式的动画代码，在一个模拟的 Dock 里表演；状态是示例数据。
@available(macOS 15.0, *)
final class Film: NSObject, SCRecordingOutputDelegate {
    struct Scene { let app: String, caption: String, status: String?, tone: Intro.Tone, mood: Mood, hold: Double }
    static let W: CGFloat = 720, H: CGFloat = 405, icon: CGFloat = 54

    let scenes = [
        Scene(app: "Slack", caption: T("鼠标停上去，它就出来介绍自己", "Hover an icon and it introduces itself"), status: T("已运行 3 小时", "Up 3 hr"), tone: .running, mood: Mood(), hold: 3.9),
        Scene(app: "Finder", caption: T("掏出它管的东西", "It pulls out what it looks after"), status: T("运行中", "Running"), tone: .running, mood: Mood(), hold: 3.4),
        Scene(app: "DeepSeek", caption: T("鲸鱼会喷水", "The whale spouts"), status: T("已运行 40 分钟", "Up 40 min"), tone: .running, mood: Mood(), hold: 3.4),
        Scene(app: "Antigravity", caption: T("名叫反重力，就真的失重", "Antigravity really floats"), status: T("已运行 2 小时", "Up 2 hr"), tone: .running, mood: Mood(), hold: 3.5),
        Scene(app: "Trash", caption: T("废纸篓负责吃", "The Trash gets fed"), status: nil, tone: .idle, mood: Mood(), hold: 3.2),
        Scene(app: "Gmail", caption: T("4 条待处理，掉 4 颗珠子催你", "4 waiting? 4 beads drop"), status: T("4 条待处理", "4 waiting for you"), tone: .alert, mood: Mood(alerts: 4), hold: 5.6),
        Scene(app: "Claude", caption: T("CPU 高，就转得飞快还冒汽", "High CPU? It spins fast and steams"), status: T("已运行 5 小时 · CPU 120%", "Up 5 hr · CPU 120%"), tone: .running, mood: Mood(load: 1.2), hold: 4.4),
        Scene(app: "Gemini", caption: T("太久没打开，抖抖灰，接着睡", "Unopened for weeks? Dusty, then back to sleep"), status: T("上次打开：3周前", "Last opened 3 weeks ago"), tone: .idle, mood: Mood(asleep: true, dusty: true), hold: 7.0),
    ]
    let order = ["Finder", "Gemini", "Slack", "DeepSeek", "Claude", "Antigravity", "Gmail", "Trash"]
    let out: URL
    let win = NSWindow(contentRect: CGRect(x: 0, y: 0, width: Film.W, height: Film.H), styleMask: .borderless, backing: .buffered, defer: false)
    let pointer = CALayer(), caption = CATextLayer(), sub = CATextLayer()
    var stream: SCStream?

    init(_ path: String) { out = URL(fileURLWithPath: path) }

    func url(_ n: String) -> URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return ["/Applications/\(n).app", "\(home)/Applications/Chrome Apps.localized/\(n).app", "/System/Library/CoreServices/\(n).app"]
            .first { FileManager.default.fileExists(atPath: $0) }.map { URL(fileURLWithPath: $0) }
    }
    func image(_ n: String) -> NSImage { n == "Trash" ? NSImage(named: NSImage.trashFullName)! : NSWorkspace.shared.icon(forFile: url(n)?.path ?? "/") }
    /// 与真实 Dock 项相同的结构：上方是图标，下方留出圆点
    func frame(_ n: String) -> CGRect {
        let step = Film.icon + 8, x0 = (Film.W - step * CGFloat(order.count) + 8) / 2
        return CGRect(x: x0 + step * CGFloat(order.firstIndex(of: n)!), y: 17, width: Film.icon, height: Film.icon + 10)
    }

    func text(_ l: CATextLayer, _ size: CGFloat, _ w: NSFont.Weight, y: CGFloat) {
        l.font = NSFont.systemFont(ofSize: size, weight: w); l.fontSize = size; l.alignmentMode = .center; l.contentsScale = 2
        l.foregroundColor = NSColor.white.cgColor; l.frame = CGRect(x: 0, y: y, width: Film.W, height: size * 1.4)
        l.zPosition = 900
        win.contentView!.layer!.addSublayer(l)
    }
    func say(_ l: CATextLayer, _ s: String) {
        CATransaction.begin(); CATransaction.setAnimationDuration(0.3); l.string = s; l.opacity = s.isEmpty ? 0 : 1; CATransaction.commit()
    }
    func after(_ t: Double, _ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + t, execute: f) }

    func build() {
        let v = NSView(frame: win.contentLayoutRect); v.wantsLayer = true; win.contentView = v
        let bg = CAGradientLayer(); bg.frame = v.bounds; bg.zPosition = -10
        bg.colors = [NSColor(srgbRed: 0.27, green: 0.38, blue: 0.53, alpha: 1).cgColor, NSColor(srgbRed: 0.56, green: 0.68, blue: 0.78, alpha: 1).cgColor]
        bg.startPoint = CGPoint(x: 0.5, y: 0); bg.endPoint = CGPoint(x: 0.5, y: 1)
        v.layer!.addSublayer(bg)
        let a = frame(order.first!), b = frame(order.last!), bar = CALayer()
        bar.frame = CGRect(x: a.minX - 10, y: 12, width: b.maxX - a.minX + 20, height: a.height + 14)
        bar.backgroundColor = NSColor(white: 1, alpha: 0.24).cgColor; bar.cornerRadius = 21; bar.cornerCurve = .continuous
        v.layer!.addSublayer(bar)
        for n in order {
            let l = CALayer(); l.frame = Act.iconRect(frame(n), W: Film.W); l.contents = Sculptor.cgImage(Sculptor.bitmap(image(n))); l.minificationFilter = .trilinear
            v.layer!.addSublayer(l)
        }
        let cur = NSCursor.arrow.image
        pointer.contents = cur.layerContents(forContentsScale: 4); pointer.bounds = CGRect(origin: .zero, size: CGSize(width: cur.size.width * 1.3, height: cur.size.height * 1.3))
        pointer.anchorPoint = CGPoint(x: 0.25, y: 0.85); pointer.position = CGPoint(x: 560, y: 170); pointer.zPosition = 950
        v.layer!.addSublayer(pointer)
        text(caption, 24, .semibold, y: 358); text(sub, 15, .medium, y: 332)
        caption.opacity = 0; sub.opacity = 0
        win.level = .normal; win.isReleasedWhenClosed = false
        win.setFrameOrigin(NSScreen.main!.frame.origin); win.orderBack(nil)
    }

    func run() {
        build()
        let art = Dictionary(uniqueKeysWithValues: order.map { ($0, Sculptor.sculpt(image($0))) })
        Task { @MainActor in
            do {
                try await Task.sleep(for: .seconds(0.5))
                let c = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
                guard let w = c.windows.first(where: { $0.windowID == CGWindowID(win.windowNumber) }) else { print("找不到窗口"); exit(1) }
                let conf = SCStreamConfiguration(); conf.width = 1440; conf.height = 810; conf.showsCursor = false
                conf.minimumFrameInterval = CMTime(value: 1, timescale: 60); conf.ignoreShadowsSingleWindow = true
                let s = SCStream(filter: SCContentFilter(desktopIndependentWindow: w), configuration: conf, delegate: nil)
                let r = SCRecordingOutputConfiguration(); r.outputURL = out; r.videoCodecType = .h264; r.outputFileType = .mp4
                try s.addRecordingOutput(SCRecordingOutput(configuration: r, delegate: self))
                try await s.startCapture(); stream = s
                play(art)
            } catch { print("录制失败", error); exit(1) }
        }
    }

    func play(_ art: [String: Sculpture]) {
        after(0.2) { self.say(self.caption, T("亮相", "Liangxiang")); self.say(self.sub, T("让 Dock 图标跳出来，演给你看", "Your Dock icons, putting on a show")) }
        var t = 2.1
        let lines = Intros.load(Intros.builtin)
        for (i, s) in scenes.enumerated() {
            let f = frame(s.app), u = url(s.app)
            after(t) {
                if i == 0 { self.say(self.sub, "") }
                self.say(self.caption, s.caption)
                CATransaction.begin(); CATransaction.setAnimationDuration(0.5)
                CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(controlPoints: 0.4, 0, 0.1, 1))
                self.pointer.position = CGPoint(x: f.midX + 8, y: f.midY - 8)
                CATransaction.commit()
            }
            var act: Act?
            after(t + 0.65) {
                let item = DockItem(element: AXUIElementCreateSystemWide(), title: s.app, subrole: s.app == "Trash" ? "AXTrashDockItem" : "", url: u, badge: nil, fixedFrame: f)
                let id = u.flatMap { Bundle(url: $0)?.bundleIdentifier } ?? "trash"
                CATransaction.begin(); CATransaction.setDisableActions(true)
                act = Act(item: item, art: art[s.app]!, intro: Intro(name: s.app, line: lines[id] ?? "", status: s.status, tone: s.tone, mood: s.mood),
                          in: self.win.contentView!, frame: CGRect(x: 0, y: 0, width: Film.W, height: Film.H), scale: 2)
                act!.enter(); CATransaction.commit()
            }
            after(t + 0.65 + s.hold) { act?.exit {} }
            t += s.hold + 0.75
        }
        after(t + 0.3) {
            self.say(self.caption, T("亮相 · 开源", "Liangxiang · Open source")); self.say(self.sub, "github.com/starding/liangxiang")
            CATransaction.begin(); CATransaction.setAnimationDuration(0.6); self.pointer.position = CGPoint(x: 600, y: 170); CATransaction.commit()
        }
        after(t + 2.8) { Task { try? await self.stream?.stopCapture() } }
    }
    func recordingOutputDidFinishRecording(_ r: SCRecordingOutput) { print("已保存", out.path); exit(0) }
    func recordingOutput(_ r: SCRecordingOutput, didFailWithError e: Error) { print("录制失败", e); exit(1) }
}

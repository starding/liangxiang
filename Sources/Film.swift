import AppKit
import AVFoundation
import ScreenCaptureKit

/// 录制演示视频：--film 输出.mp4
/// 用正式的动画代码，在一个模拟的 Dock 里表演；状态是示例数据。
/// 不跟着时钟录：一帧一帧往前推，每帧等画面更新了再截，电脑再忙也不会丢帧。
final class Film {
    struct Take { let app: String, caption: String, status: String?, tone: Intro.Tone, mood: Mood, hold: Double }
    static let W: CGFloat = 576, H: CGFloat = 400, icon: CGFloat = 54, fps = 60

    let takes = [
        Take(app: "Slack", caption: T("停满 1 秒，它跳出来介绍自己", "Stay a second and it introduces itself"), status: T("已运行 3 小时", "Up 3 hr"), tone: .running, mood: Mood(), hold: 3.9),
        Take(app: "Finder", caption: T("掏出它管的东西", "It pulls out what it looks after"), status: T("运行中", "Running"), tone: .running, mood: Mood(), hold: 3.4),
        Take(app: "DeepSeek", caption: T("鲸鱼会喷水", "The whale spouts"), status: T("已运行 40 分钟", "Up 40 min"), tone: .running, mood: Mood(), hold: 3.4),
        Take(app: "Antigravity", caption: T("名叫反重力，就真的失重", "Antigravity really floats"), status: T("已运行 2 小时", "Up 2 hr"), tone: .running, mood: Mood(), hold: 3.5),
        Take(app: "Trash", caption: T("废纸篓负责吃", "The Trash gets fed"), status: nil, tone: .idle, mood: Mood(), hold: 3.2),
        Take(app: "Gmail", caption: T("4 条待处理，掉 4 颗珠子催你", "4 waiting? 4 beads drop"), status: T("4 条待处理", "4 waiting for you"), tone: .alert, mood: Mood(alerts: 4), hold: 5.6),
        Take(app: "Claude", caption: T("CPU 高，就转得飞快还冒汽", "High CPU? It spins fast and steams"), status: T("已运行 5 小时 · CPU 120%", "Up 5 hr · CPU 120%"), tone: .running, mood: Mood(load: 1.2), hold: 4.4),
        Take(app: "Gemini", caption: T("太久没打开，抖抖灰，接着睡", "Unopened for weeks? Dusty, then back to sleep"), status: T("上次打开：3周前", "Last opened 3 weeks ago"), tone: .idle, mood: Mood(asleep: true, dusty: true), hold: 7.0),
    ]
    let order = ["Finder", "Gemini", "Slack", "DeepSeek", "Claude", "Antigravity", "Gmail", "Trash"]
    let out: URL
    /// 画面下面多出一条，每帧换一种灰，用来确认截到的是这一帧；不进视频
    static let strip: CGFloat = 2
    let win = NSWindow(contentRect: CGRect(x: 0, y: 0, width: Film.W, height: Film.H + Film.strip), styleMask: .borderless, backing: .buffered, defer: false)
    let mark = CALayer(), scene = NSView(), set = NSView(), pointer = CALayer(), caption = CATextLayer(), sub = CATextLayer()
    private let tip = CAShapeLayer(), tag = CATextLayer()       // 停在图标上时，Dock 自己显示名字的气泡
    private var clock = 0.0, length = 0.0, camera = SIMD3<Double>(1, 0, 0)      // camera：放大多少、挪多少
    private var plan: [(at: Double, run: () -> Void)] = [], moves: [(from: Double, to: Double, step: (Double) -> Void)] = [], acts: [Act] = []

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
        scene.layer!.addSublayer(l)
    }
    /// 圆角的气泡，下面有个小尾巴
    private func name(_ n: String?) {
        tip.opacity = n == nil ? 0 : 1; guard let n else { return }
        let i = Act.iconRect(frame(n)), s = Act.label(n), x = s.width / 2, p = CGMutablePath()
        p.addRoundedRect(in: CGRect(origin: .zero, size: s), cornerWidth: s.height / 2, cornerHeight: s.height / 2)
        p.move(to: CGPoint(x: x - 9, y: 0)); p.addQuadCurve(to: CGPoint(x: x, y: -6), control: CGPoint(x: x - 4, y: -1)); p.addQuadCurve(to: CGPoint(x: x + 9, y: 0), control: CGPoint(x: x + 4, y: -1)); p.closeSubpath()
        tip.path = p; tip.frame = CGRect(origin: CGPoint(x: i.midX - x, y: i.maxY + Act.gap), size: s); tag.frame = CGRect(x: 0, y: 3.5, width: s.width, height: 19); tag.string = n
    }
    /// 几道起伏的坡，有明有暗，才看得出玻璃透不透
    static func wallpaper() -> CGImage {
        let w = W * 2, h = H * 2, c = CGContext(data: nil, width: Int(w), height: Int(h), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        func rgb(_ x: UInt32) -> CGColor { CGColor(srgbRed: CGFloat(x >> 16) / 255, green: CGFloat(x >> 8 & 255) / 255, blue: CGFloat(x & 255) / 255, alpha: 1) }
        func fill(_ a: UInt32, _ b: UInt32, _ top: CGFloat, _ low: CGFloat) { c.drawLinearGradient(CGGradient(colorsSpace: nil, colors: [rgb(a), rgb(b)] as CFArray, locations: [0, 1])!, start: CGPoint(x: 0, y: top), end: CGPoint(x: 0, y: low), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]) }
        fill(0x3E7BD6, 0xBFD8F6, h, h * 0.45)
        for (y, tall, long, shift, a, b) in [(0.60, 0.07, 1.5, 0.3, 0x8FB4F4, 0x5E86E4), (0.47, 0.09, 1.2, 2.1, 0xB9A2F2, 0x7D6BDC), (0.33, 0.08, 1.4, 4.0, 0xF3A9C4, 0xC777BE), (0.17, 0.07, 1.1, 5.4, 0xFFD0A6, 0xF29A94)] as [(CGFloat, CGFloat, CGFloat, CGFloat, UInt32, UInt32)] {
            let p = CGMutablePath(); p.move(to: .zero)
            for x in stride(from: 0, through: w, by: 4) { p.addLine(to: CGPoint(x: x, y: h * (y + tall * sin(x / w * long * 2 * .pi + shift) * (0.6 + 0.4 * x / w)))) }
            p.addLine(to: CGPoint(x: w, y: 0)); p.closeSubpath()
            c.saveGState(); c.addPath(p); c.clip(); fill(a, b, h * (y + tall), h * (y - 0.22)); c.restoreGState()
        }
        return c.makeImage()!
    }
    func after(_ t: Double, _ f: @escaping () -> Void) { plan.append((t, f)) }
    /// 从此刻起花 d 秒，把 k 从 0 推到 1
    func animate(_ d: Double, _ step: @escaping (Double) -> Void) { moves.append((clock, clock + d, step)) }
    func say(_ l: CATextLayer, _ s: String) {
        let was = Double(l.opacity)
        animate(0.4) { k in if k < 0.4 { l.opacity = Float(was * (1 - k / 0.4)) } else { l.string = s; l.opacity = s.isEmpty ? 0 : Float((k - 0.4) / 0.6) } }
    }
    func glide(_ p: CGPoint, _ d: Double) { let a = pointer.position; animate(d) { [self] k in pointer.position = CGPoint(x: a.x + (p.x - a.x) * k, y: a.y + (p.y - a.y) * k) } }

    func build() {
        // 字幕在外层，推近镜头时不跟着放大
        let root = NSView(frame: win.contentLayoutRect); root.wantsLayer = true; win.contentView = root
        mark.frame = CGRect(x: 0, y: 0, width: Film.W, height: Film.strip); root.layer!.addSublayer(mark)
        scene.frame = CGRect(x: 0, y: Film.strip, width: Film.W, height: Film.H); scene.wantsLayer = true; root.addSubview(scene)
        let v = set; v.frame = scene.bounds; v.wantsLayer = true; scene.addSubview(v)
        let bg = CALayer(); bg.frame = scene.bounds; bg.zPosition = -10; bg.contents = Film.wallpaper(); scene.layer!.insertSublayer(bg, at: 0)
        let a = frame(order.first!), b = frame(order.last!), bar = CALayer(), shelf = NSView(frame: v.bounds)
        bar.frame = CGRect(x: a.minX - 10, y: 12, width: b.maxX - a.minX + 20, height: a.height + 7)
        bar.backgroundColor = CGColor(gray: 1, alpha: 0.42); bar.cornerRadius = 21; bar.cornerCurve = .continuous
        shelf.wantsLayer = true; v.addSubview(shelf); shelf.layer!.addSublayer(bar)
        for n in order {
            let l = CALayer(); l.frame = Act.iconRect(frame(n)); l.contents = Sculptor.cgImage(Sculptor.bitmap(image(n))); l.minificationFilter = .trilinear
            shelf.layer!.addSublayer(l)
        }
        tip.fillColor = CGColor(gray: 1, alpha: 0.5); tip.opacity = 0; shelf.layer!.addSublayer(tip); tip.addSublayer(tag)
        tag.font = NSFont.systemFont(ofSize: 15); tag.fontSize = 15; tag.alignmentMode = .center; tag.contentsScale = 5; tag.foregroundColor = CGColor(gray: 0, alpha: 0.85)
        let cur = NSCursor.arrow.image
        pointer.contents = cur.layerContents(forContentsScale: 4); pointer.bounds = CGRect(origin: .zero, size: CGSize(width: cur.size.width * 1.3, height: cur.size.height * 1.3))
        pointer.anchorPoint = CGPoint(x: 0.25, y: 0.85); pointer.position = CGPoint(x: Film.W - 90, y: 170); pointer.zPosition = 950
        v.layer!.addSublayer(pointer)
        text(caption, 22, .semibold, y: Film.H - 44); text(sub, 14, .medium, y: Film.H - 68)
        caption.opacity = 0; sub.opacity = 0
        // 放在屏幕外，角上露 2 个像素，不挡人。所有桌面上都有，切换桌面时才不会被淡出
        win.level = .screenSaver; win.ignoresMouseEvents = true; win.isReleasedWhenClosed = false; win.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
        let s = NSScreen.main!.frame; win.setFrameOrigin(CGPoint(x: s.minX - Film.W + 2, y: s.minY - win.frame.height + 2)); win.orderFrontRegardless()
    }

    func run() {
        guard let painter = Painter.shared else { print("没有 Metal"); exit(1) }
        NSApp.appearance = NSAppearance(named: .aqua); build(); play(Dictionary(uniqueKeysWithValues: order.map { ($0, Art(image($0), painter)) })); plan.sort { $0.at < $1.at }
        Task { @MainActor in
            do { try await shoot(); print("已保存", out.path); exit(0) } catch { print("录制失败", error); exit(1) }
        }
    }

    @MainActor private func shoot() async throws {
        try await Task.sleep(for: .seconds(0.5))
        let all = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false), id = CGWindowID(win.windowNumber)
        guard let w = all.windows.first(where: { $0.windowID == id }) else { throw CocoaError(.featureUnsupported) }
        let wide = Int(Film.W * 2), high = Int(Film.H * 2), below = Int(Film.strip * 2), filter = SCContentFilter(desktopIndependentWindow: w), conf = SCStreamConfiguration()
        conf.width = wide; conf.height = high + below; conf.showsCursor = false; conf.ignoreShadowsSingleWindow = true; conf.colorSpaceName = CGColorSpace.sRGB
        try? FileManager.default.removeItem(at: out)
        let writer = try AVAssetWriter(url: out, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: wide, AVVideoHeightKey: high, AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 24_000_000]])
        let feed = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: wide, kCVPixelBufferHeightKey as String: high])
        writer.add(input); guard writer.startWriting() else { throw writer.error! }; writer.startSession(atSourceTime: .zero)
        for i in 0..<Int(length * Double(Film.fps)) {
            clock = Double(i) / Double(Film.fps); let grey = i % 5 * 255 / 4
            CATransaction.begin(); CATransaction.setDisableActions(true)
            while let p = plan.first, p.at <= clock { plan.removeFirst(); p.run() }
            for m in moves { m.step(Double(Motion.ease(clock, m.from, m.to))) }
            moves.removeAll { $0.to <= clock }
            for a in acts { a.advance(1 / Double(Film.fps)) }
            mark.backgroundColor = CGColor(gray: CGFloat(grey) / 255, alpha: 1)
            CATransaction.commit(); CATransaction.flush()

            var shot: CGImage
            repeat { shot = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: conf) } while abs(Film.grey(shot, below) - grey) > 20
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
            var b: CVPixelBuffer?; CVPixelBufferPoolCreatePixelBuffer(nil, feed.pixelBufferPool!, &b); CVPixelBufferLockBaseAddress(b!, [])
            let c = CGContext(data: CVPixelBufferGetBaseAddress(b!), width: wide, height: high, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(b!), space: CGColorSpace(name: CGColorSpace.sRGB)!,
                              bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
            c.draw(shot, in: CGRect(x: 0, y: -below, width: wide, height: high + below)); CVPixelBufferUnlockBaseAddress(b!, [])
            guard feed.append(b!, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: CMTimeScale(Film.fps))) else { throw writer.error! }
        }
        input.markAsFinished(); await writer.finishWriting()
    }
    /// 最下面那一条的灰度
    private static func grey(_ i: CGImage, _ below: Int) -> Int {
        var p: UInt8 = 0
        CGContext(data: &p, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 1, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)!.draw(i.cropping(to: CGRect(x: i.width / 2, y: i.height - below / 2, width: 1, height: 1))!, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return Int(p)
    }

    /// 推近到某个图标；nil 回到全景
    func zoom(_ n: String?, _ d: Double) {
        let l = set.layer!, was = camera; var goal = SIMD3<Double>(1, 0, 0)
        if let n {
            let k: CGFloat = 2.6, f = frame(n), m = CGPoint(x: l.bounds.width * l.anchorPoint.x, y: l.bounds.height * l.anchorPoint.y)
            // 让图标落在画面中间偏下
            let x = min(max(f.midX, Film.W / 2 / k), Film.W - Film.W / 2 / k)
            goal = SIMD3(k, Film.W / 2 - m.x - (x - m.x) * k, 150 - m.y - (f.midY - m.y) * k)
        }
        animate(d) { [self] k in camera = was + (goal - was) * k; l.sublayerTransform = CATransform3DScale(CATransform3DMakeTranslation(camera.y, camera.z, 0), camera.x, camera.x, 1) }
    }

    /// 用正式的代码在模拟的 Dock 上演
    func act(_ n: String, _ art: Art, status: String? = nil, tone: Intro.Tone = .idle, mood: Mood = Mood(), zoom: CGFloat = 1, from: CGPoint? = nil) -> Act {
        let id = url(n).flatMap { Bundle(url: $0)?.bundleIdentifier } ?? "trash", o = CGPoint(x: win.frame.minX, y: win.frame.minY + Film.strip)
        let item = DockItem(element: AXUIElementCreateSystemWide(), title: n, subrole: n == "Trash" ? "AXTrashDockItem" : "", url: url(n), badge: nil, fixedFrame: frame(n).offsetBy(dx: o.x, dy: o.y))
        let how = (Intros.load(Bundle.main.url(forResource: "acts", withExtension: "json"))[id] ?? "").split(separator: " ").map(String.init)
        let cast = Cast(art, kind: how.first.flatMap(Kind.init), props: Array(how.dropFirst()), asleep: mood.asleep, dark: false, glass: Glass.on, Painter.shared!)
        let a = Act(item, cast, Intro(name: n, line: Intros.load(Intros.builtin)[id] ?? "", status: status, tone: tone, mood: mood), in: set, origin: o, scale: 2 * zoom, dark: false, painter: Painter.shared!,
                    from: from.map { CGPoint(x: o.x + $0.x, y: o.y + $0.y) }, pointer: { [self] in CGPoint(x: o.x + pointer.position.x, y: o.y + pointer.position.y) })
        a.enter(byHand: true); acts.append(a); if zoom == 1 { name(n) }; return a
    }
    func end(_ a: Act?) { name(nil); a?.exit { [self] in acts.removeAll { $0 === a } } }

    /// 平时的样子：划过不动，停下来轻轻动一下，来回划它会跟着动。返回下一段的开始时间
    func warmup(_ art: [String: Art], at t: Double) -> Double {
        let y = frame("Slack").midY - 8, sweep = frame("Gmail").midX
        after(t) { self.say(self.sub, ""); self.say(self.caption, T("划过，不打扰", "Pass by and they stay quiet")); self.pointer.position = CGPoint(x: self.frame("Finder").midX, y: y) }
        after(t + 0.5) { self.glide(CGPoint(x: sweep, y: y), 1.5) }
        var now = t + 2.4
        for (i, n) in ["DeepSeek", "Gmail", "Slack", "Finder"].enumerated() {
            let f = frame(n), at = now, last = i == 3
            var act: Act?
            after(at) {
                if i == 0 { self.say(self.caption, T("停下，轻轻动一下", "Pause and they stir")) }
                if last { self.say(self.caption, T("来回划，它跟着你", "Move around and they follow")) }
                self.glide(CGPoint(x: f.midX - 4, y: y), 0.45); self.zoom(n, 0.45)
            }
            after(at + 0.5) { act = self.act(n, art[n]!, zoom: 2.6, from: CGPoint(x: f.minX, y: y)) }
            let hold = last ? 2.6 : 1.2
            if last { for (k, x) in [16.0, -18, 16, -6].enumerated() { after(at + 1.0 + Double(k) * 0.42) { act?.wake(); self.glide(CGPoint(x: f.midX + x, y: y), 0.38) } } }
            after(at + 0.5 + hold) { self.end(act) }
            now = at + 0.65 + hold
        }
        after(now) { self.zoom(nil, 0.5) }
        return now + 0.5
    }

    func play(_ art: [String: Art]) {
        after(0.2) { self.say(self.caption, T("亮相", "Liangxiang")); self.say(self.sub, T("让 Dock 图标跳出来，演给你看", "Your Dock icons, putting on a show")) }
        var t = warmup(art, at: 2.1)
        for (i, s) in takes.enumerated() {
            let f = frame(s.app)
            after(t) {
                if i == 0 { self.say(self.sub, "") }
                self.say(self.caption, s.caption)
                self.glide(CGPoint(x: f.midX + 6, y: f.midY - 8), 0.45)
            }
            var act: Act?
            // 第一场演全过程：先动一下，蹲下，再跳
            let wait = i == 0 ? 0.9 : 0.25
            after(t + 0.45) { act = self.act(s.app, art[s.app]!, status: s.status, tone: s.tone, mood: s.mood, from: CGPoint(x: f.maxX, y: f.midY)) }
            after(t + 0.45 + wait - 0.25) { act?.brace(true) }
            after(t + 0.45 + wait) { act?.launch() }
            after(t + 0.45 + wait + s.hold) { self.end(act) }
            t += s.hold + wait + 0.95
        }
        after(t + 0.3) {
            self.say(self.caption, T("亮相 · 开源", "Liangxiang · Open source")); self.say(self.sub, "github.com/starding/liangxiang")
            self.glide(CGPoint(x: Film.W - 60, y: 170), 0.6)
        }
        length = t + 2.8
    }
}

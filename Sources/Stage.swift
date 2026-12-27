import AppKit
import SwiftUI

struct Card: View {
    let intro: Intro
    var brief = false      // 探头时只有一行
    @Environment(\.colorScheme) var scheme
    var body: some View { if brief { line } else { full } }
    var line: some View {
        HStack(spacing: 7) {
            Text(intro.name).font(.system(size: 13, weight: .semibold))
            Circle().fill(color).frame(width: 6, height: 6)
            Text(intro.status ?? "").font(.system(size: 13)).monospacedDigit().foregroundStyle(.secondary)
        }
        .fixedSize().padding(.horizontal, 14).frame(height: 36)
        .background(Capsule(style: .continuous).fill(scheme == .dark ? Color(white: 0.15) : .white))
    }
    var full: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(intro.name).font(.system(size: 15, weight: .semibold))
            if !intro.line.isEmpty { Text(intro.line).font(.system(size: 13)).lineSpacing(2).fixedSize(horizontal: false, vertical: true) }
            if let s = intro.status {
                HStack(spacing: 5) {
                    Circle().fill(color).frame(width: 6, height: 6)
                    Text(s).font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary)
                }.padding(.top, 2)
            }
        }
        .frame(width: wraps ? 230 : nil, alignment: .leading)
        .fixedSize()
        .padding(.horizontal, 16).padding(.vertical, 13)
        .frame(minWidth: 150, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(scheme == .dark ? Color(white: 0.15) : .white))
    }
    /// 先定宽度再量高度，否则两行文字会按一行计算
    var wraps: Bool { (intro.line as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 13)]).width > 228 }
    var color: Color { switch intro.tone { case .running: .green; case .alert: .orange; case .idle: .gray } }
}

final class StagePanel: NSPanel {
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false; backgroundColor = .clear; hasShadow = false
        ignoresMouseEvents = true; isReleasedWhenClosed = false
        animationBehavior = .none     // 系统的淡出会在图标上留一团残影
        level = .screenSaver
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        let v = NSView(); v.wantsLayer = true; contentView = v
    }
    override func constrainFrameRect(_ r: NSRect, to s: NSScreen?) -> NSRect { r }
    override var canBecomeKey: Bool { false }
}

/// 三档动作：原位动一下、探头说一句、完整表演
enum Mode { case nudge, peek, full }

/// 一个图标的一次出场。
final class Act {
    static let size: CGFloat = 116, depth: CGFloat = 11
    let item: DockItem, mode: Mode
    private let layer = CALayer(), actor = CALayer(), flex = CATransformLayer(), body = CATransformLayer()
    private let tile = CALayer()
    private let shade = CAGradientLayer()
    private let card: NSHostingView<Card>
    private let home: CGPoint, peak: CGPoint, homeScale: CGFloat
    private let motion: Motion
    private let props: Props
    private var partLayers: [(CATransformLayer, CGPoint)] = []
    private let art: Sculpture, scale: CGFloat, floor: CGFloat, span: ClosedRange<CGFloat>, names: [String]
    private let calm = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    // 平时的小动作：逐帧跟着鼠标算
    private let view: NSView, from: CGPoint?, pointer: () -> CGPoint
    private var spirit: Spirit?, link: CADisplayLink?, moves: Any?, clock = 0.0, seen: SIMD2<Float>?
    private var centre = CGPoint.zero, width: CGFloat = 1, leaving: Date?, spot = CGRect.zero, done: (() -> Void)?

    init(item: DockItem, art: Sculpture, intro: Intro, in view: NSView, frame: CGRect, scale: CGFloat, mode: Mode = .full,
         from: CGPoint? = nil, pointer: @escaping () -> CGPoint = { NSEvent.mouseLocation }) {
        self.view = view; self.from = from; self.pointer = pointer
        self.mode = mode; self.item = item; self.art = art
        self.scale = scale
        let o = frame.origin
        let f = item.frame.offsetBy(dx: -o.x, dy: -o.y), W = frame.width, H = frame.height
        let icon = Act.iconRect(f, W: W)
        home = CGPoint(x: icon.midX, y: icon.midY)
        homeScale = icon.width / Act.size
        spot = item.frame

        card = NSHostingView(rootView: Card(intro: intro, brief: mode == .peek))
        let cs = card.fittingSize
        var c: CGPoint
        switch Act.edge(f, W: W) {
        case .left: c = CGPoint(x: f.maxX + 8, y: f.midY - cs.height/2)
        case .right: c = CGPoint(x: f.minX - 8 - cs.width, y: f.midY - cs.height/2)
        case .bottom: c = CGPoint(x: f.midX - cs.width/2, y: f.maxY + (mode == .peek ? 2 : 4))
        }
        c.x = min(max(c.x, 10), W - cs.width - 10)
        c.y = min(max(c.y, 10), H - cs.height - Act.size - 20)
        card.frame = CGRect(origin: c, size: cs)
        let px = Act.edge(f, W: W) == .bottom ? min(max(home.x, c.x + 40), c.x + cs.width - 40) : c.x + cs.width/2
        switch mode {
        case .nudge: peak = home
        case .peek: peak = CGPoint(x: min(max(home.x, c.x + 30), c.x + cs.width - 30), y: c.y + cs.height + Act.size * Motion.peekSize * 0.13)
        case .full: peak = CGPoint(x: px, y: c.y + cs.height + Act.size * (0.5 - art.foot) - 2)
        }
        floor = c.y + cs.height; span = c.x...(c.x + cs.width)
        let act = Intros.act(item)
        names = act.props
        var kind = act.kind ?? art.move.kind
        if art.parts.isEmpty, [.burst, .grow, .steps].contains(kind) { kind = .plain }   // 拆不开就蹦跳
        motion = Motion(home: CGPoint(x: home.x - peak.x, y: home.y - peak.y), homeSize: homeScale, kind: kind, mood: intro.mood,
                        side: item.title.unicodeScalars.reduce(0) { $0 + Int($1.value) } % 2 == 0 ? 1 : -1)
        props = Props(dark: NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua, scale: scale)

        view.layer!.addSublayer(layer)
        layer.frame = view.bounds
        // 图形出去后盖住 Dock 里的原图标，避免同时看到两个
        tile.contents = mode == .nudge ? nil : art.emptyTile
        tile.frame = icon; tile.contentsGravity = .resize; tile.minificationFilter = .trilinear
        if let b = item.badge, !b.isEmpty {     // 给右上角的角标留个口子
            let u = icon.width / 39, r = 7.7 * u, w = 2*r + CGFloat(b.count - 1) * 6 * u
            let target = mode == .nudge ? layer : tile, q = mode == .nudge ? home : CGPoint(x: icon.width/2, y: icon.height/2)
            let path = CGMutablePath(); path.addRect(target.bounds)
            path.addPath(CGPath(roundedRect: CGRect(x: q.x + 11.5*u + r - w, y: q.y + 10.5*u - r, width: w, height: 2*r), cornerWidth: r, cornerHeight: r, transform: nil))
            let m = CAShapeLayer(); m.path = path; m.fillRule = .evenOdd; target.mask = m
        }
        layer.addSublayer(tile)
        if mode != .nudge { view.addSubview(card) }
        card.wantsLayer = true
        card.layer!.masksToBounds = false
        card.layer!.shadowColor = .black; card.layer!.shadowOpacity = 0.28; card.layer!.shadowRadius = 14; card.layer!.shadowOffset = CGSize(width: 0, height: -5)

        // 出场的图形要在卡片前面
        actor.zPosition = 500; layer.zPosition = mode == .peek ? -1 : 10   // 探头时躲在牌子后面
        shade.type = .radial
        shade.colors = [NSColor.black.withAlphaComponent(0.34).cgColor, NSColor.clear.cgColor]
        shade.startPoint = CGPoint(x: 0.5, y: 0.5); shade.endPoint = CGPoint(x: 1, y: 1)
        shade.bounds = CGRect(x: 0, y: 0, width: 74, height: 11)
        shade.position = CGPoint(x: peak.x, y: c.y + cs.height - 6)
        if mode == .full { layer.addSublayer(shade) }

        actor.bounds = CGRect(x: 0, y: 0, width: Act.size, height: Act.size)
        actor.position = peak
        var p = CATransform3DIdentity; p.m34 = -1 / 520
        actor.sublayerTransform = p
        flex.anchorPoint = CGPoint(x: 0.5, y: art.foot)   // 以脚底为支点压扁、倾斜
        for t in [flex, body] { t.frame = actor.bounds }
        actor.addSublayer(flex); flex.addSublayer(body)
        if [.burst, .grow, .steps].contains(motion.kind) {
            for q in art.parts {
                let g = CATransformLayer()
                let a = CGPoint(x: q.box.midX, y: motion.kind == .burst ? q.box.midY : q.box.minY)   // 长高时以底部为支点
                g.anchorPoint = a; g.frame = actor.bounds
                extrude(g, q.front, q.side, 8); body.addSublayer(g)
                partLayers.append((g, CGPoint(x: (a.x - 0.5) * Act.size, y: (a.y - 0.5) * Act.size)))
            }
        } else { extrude(body, art.front, art.side, 14) }
        props.layer.frame = view.bounds; props.layer.zPosition = 400
        layer.addSublayer(props.layer)
        if mode == .peek {      // 只露出牌子上沿以上的部分，进出时不会从下面漏出来
            let clip = CALayer(); clip.masksToBounds = true
            clip.frame = CGRect(x: 0, y: c.y + cs.height/2, width: W, height: Act.size * 2); clip.bounds.origin = clip.frame.origin
            layer.addSublayer(clip); clip.addSublayer(actor)
        } else if mode == .full { layer.addSublayer(actor) }
    }

    private func extrude(_ t: CATransformLayer, _ front: CGImage, _ side: CGImage, _ steps: Int) {
        for i in 0...steps {
            let l = CALayer(); l.frame = actor.bounds
            l.contents = (i == 0 || i == steps) ? front : side
            l.contentsScale = scale; l.minificationFilter = .trilinear; l.allowsEdgeAntialiasing = true
            l.zPosition = -Act.depth/2 + Act.depth * CGFloat(i) / CGFloat(steps)
            t.addSublayer(l)
        }
    }

    enum Edge { case left, right, bottom }
    static func edge(_ f: CGRect, W: CGFloat) -> Edge {
        guard f.midY > 90 else { return .bottom }
        return f.midX < W/2 ? .left : .right
    }
    /// Dock 项的区域四周有留白，图标在正中，比短边略小（实测：区域 41×53 时图标为 39）
    static func iconRect(_ f: CGRect, W: CGFloat) -> CGRect {
        let s = min(f.width, f.height) * 39 / 41
        return CGRect(x: f.midX - s/2, y: f.midY - s/2, width: s, height: s)
    }

    /// 把姿态函数采样成一组关键帧
    private func play(_ duration: Double, delay: Double = 0, loop: Bool = false, withCard: Bool = true, _ key: String, _ pose: (Double) -> Pose) {
        let n = Int(duration * 90), ps = (0...n).map { pose(duration * Double($0) / Double(n)) }
        func add(_ l: CALayer, _ path: String, _ v: [Any]) {
            let a = CAKeyframeAnimation(keyPath: path); a.values = v; a.duration = duration; a.calculationMode = .linear
            if delay > 0 { a.beginTime = CACurrentMediaTime() + delay }
            if loop { a.repeatCount = .infinity } else { a.fillMode = .forwards; a.isRemovedOnCompletion = false }
            l.add(a, forKey: key + path)
        }
        add(actor, "position", ps.map { NSValue(point: CGPoint(x: peak.x + $0.x, y: peak.y + $0.y)) })
        add(actor, "transform.scale", ps.map { $0.size })
        add(flex, "transform", ps.map { NSValue(caTransform3D: CATransform3DRotate(CATransform3DMakeScale($0.sx, $0.sy, 1), $0.lean, 0, 0, 1)) })
        add(body, "transform", ps.map { NSValue(caTransform3D: CATransform3DRotate(CATransform3DMakeRotation($0.turn, 0, 1, 0), $0.wheel, 0, 0, 1)) })
        if withCard {
            add(card.layer!, "transform.translation.y", ps.map { $0.card })
            add(shade, "opacity", ps.map { max(0, 1 - abs($0.y - $0.card) / 45) })
        }
    }
    private func fade(_ l: CALayer, _ from: Float, _ to: Float, _ d: Double, delay: Double = 0) {
        let a = CABasicAnimation(keyPath: "opacity"); a.fromValue = from; a.toValue = to; a.duration = d
        a.beginTime = CACurrentMediaTime() + delay; a.fillMode = .both; a.isRemovedOnCompletion = false
        l.add(a, forKey: "fade")
    }

    private func playParts(_ d: Double, _ f: (Int, CGPoint, Double) -> PartPose) {
        for (i, (l, o)) in partLayers.enumerated() {
            let n = Int(d * 90)
            let a = CAKeyframeAnimation(keyPath: "transform"); a.duration = d; a.calculationMode = .linear
            a.values = (0...n).map { k in
                let q = f(i, o, d * Double(k) / Double(n))
                return NSValue(caTransform3D: CATransform3DScale(CATransform3DRotate(CATransform3DMakeTranslation(q.x, q.y, q.z), q.spin, 0, 0, 1), q.sx, q.sy, 1))
            }
            l.add(a, forKey: "part")
        }
    }

    func enter() {
        if item.fixedFrame == nil || mode == .nudge {
            link = view.displayLink(target: self, selector: #selector(tick)); link!.add(to: .main, forMode: .common)
        }
        switch mode {
        case .nudge:
            guard !calm else { layer.isHidden = true; link?.invalidate(); link = nil; return }
            let f = tile.frame, w = view.convert(CGPoint.zero, to: nil), o = view.window?.frame.origin ?? .zero
            centre = CGPoint(x: f.midX + w.x + o.x, y: f.midY + w.y + o.y); width = f.width
            spirit = Spirit(art.puppet, from: from.map(local) ?? SIMD2(0, 0.4))
            tile.isHidden = true    // 第一帧核对过位置再露面
            // 停稳后不再刷新，鼠标再动才醒
            moves = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { [weak self] _ in self?.link?.isPaused = false }
            return
        case .peek:
            fade(card.layer!, 0, 1, 0.07)
            if calm { actor.transform = CATransform3DMakeScale(Motion.peekSize, Motion.peekSize, 1) } else { play(Motion.peek, withCard: false, "in", motion.peek) }
            return
        case .full: break
        }
        fade(card.layer!, 0, 1, 0.16, delay: calm ? 0 : 0.2)
        guard !calm else { fade(actor, 0, 1, 0.2); return }
        play(Motion.entry, "in", motion.enter)
        // 越忙节奏越快
        let mood = motion.mood, pace = 1 + min(mood.load, 1.5)
        play(Motion.loop / pace, delay: Motion.entry, loop: true, "idle") { self.motion.idle($0 * pace) }
        playParts(Motion.entry) { self.motion.part($0, self.partLayers.count, at: $1, $2) }
        let top = CGPoint(x: peak.x, y: peak.y + Act.size * 0.3)
        if motion.kind == .clones { props.clones(art.front, size: Act.size, center: peak, foot: art.foot) }
        if motion.kind == .spout { props.spout(from: top) }
        props.chips(names, tint: art.accent, center: peak, swallow: motion.kind == .swallow)
        if mood.alerts > 0 { props.beads(mood.alerts, from: peak, floor: floor, range: span) }
        if mood.dusty { props.dust(from: home) }
        if mood.load > 0.5 { props.steam(from: top, load: mood.load) }
        if mood.asleep { props.snore(from: top, side: motion.side) }
    }

    private func local(_ p: CGPoint) -> SIMD2<Float> { SIMD2(Float((p.x - centre.x) / width), Float((centre.y - p.y) / width)) }

    /// Dock 滑动、放大或重排时图标会挪位置。挪得快就先让开，露出真图标；停下来再对准盖上。
    private func follow() -> Bool {
        let f = item.frame
        let jump = max(abs(f.minX - spot.minX), abs(f.minY - spot.minY), abs(f.width - spot.width), abs(f.height - spot.height))
        guard jump > 0 else { return true }
        spot = f
        let s = view.window?.frame.origin ?? .zero, o = Act.iconRect(f.offsetBy(dx: -s.x, dy: -s.y), W: view.bounds.width), k = o.width / width
        centre = CGPoint(x: o.midX + s.x, y: o.midY + s.y)
        layer.setAffineTransform(CGAffineTransform(a: k, b: 0, c: 0, d: k, tx: (o.midX - home.x) + (home.x - layer.bounds.midX) * (1 - k), ty: (o.midY - home.y) + (home.y - layer.bounds.midY) * (1 - k)))
        return jump < 1.5
    }

    @objc private func tick(_ l: CADisplayLink) {
        guard let s = spirit else {     // 探头和完整表演：原图标一挪就不再盖着它
            if item.frame != spot { CATransaction.begin(); CATransaction.setDisableActions(true); tile.isHidden = true; CATransaction.commit() }
            return
        }
        let dt = Float(min(max(l.targetTimestamp - clock, 1/240), 1/30)); clock = l.targetTimestamp
        let p = leaving == nil ? local(pointer()) : nil
        s.step(dt / 2, pointer: p.map { (($0 + (seen ?? $0)) / 2) }); s.step(dt / 2, pointer: p); seen = p
        let rest = s.settled
        CATransaction.begin(); CATransaction.setDisableActions(true)
        let placed = follow()
        if !rest || tile.contents == nil { tile.contents = s.image() }
        tile.isHidden = !placed || (rest && s.neutral)
        CATransaction.commit()
        // 还盖着的时候（眼睛正看着鼠标）不能睡，否则 Dock 滑走时会落在原地
        if let e = leaving { if rest || e < Date() || !placed { finish() } } else if rest && s.neutral { l.isPaused = true }
    }

    private func finish() {
        link?.invalidate(); link = nil; spirit = nil
        if let m = moves { NSEvent.removeMonitor(m); moves = nil }
        layer.removeFromSuperlayer(); let d = done; done = nil; d?()
    }

    /// now：点击时立刻让开；平时鼠标离开后把动作收完
    func exit(now: Bool = false, done: @escaping () -> Void) {
        if mode == .nudge {
            self.done = done
            if now || link == nil { finish() } else if leaving == nil { leaving = Date() + 0.3; link!.isPaused = false }
            return
        }
        let done = { [self] in link?.invalidate(); link = nil; done() }
        if mode == .peek {      // 缩回牌子后面，再收牌子
            let t = 0.2
            let a = CABasicAnimation(keyPath: "position.y"); a.byValue = -Motion.peekDrop; a.duration = t * 0.7
            a.timingFunction = CAMediaTimingFunction(name: .easeIn); a.fillMode = .forwards; a.isRemovedOnCompletion = false
            if !calm { actor.add(a, forKey: "down") }
            fade(card.layer!, 1, 0, t * 0.5, delay: t * 0.5); fade(actor, 1, 0, 0.02, delay: t * 0.7)
            DispatchQueue.main.asyncAfter(deadline: .now() + t) { [self] in layer.removeFromSuperlayer(); card.removeFromSuperview(); done() }
            return
        }
        fade(card.layer!, card.layer!.presentation()?.opacity ?? 1, 0, 0.13)
        shade.isHidden = true
        fade(props.layer, 1, 0, 0.12)
        for (l, _) in partLayers { l.removeAllAnimations() }
        var t = 0.15
        if calm { fade(actor, 1, 0, t) } else {
            t = Motion.leave
            let now = actor.presentation() ?? actor
            let from = CGPoint(x: now.position.x - peak.x, y: now.position.y - peak.y)
            let size = now.value(forKeyPath: "transform.scale") as? CGFloat ?? 1
            for l in [actor, flex, body] as [CALayer] { l.removeAllAnimations() }
            play(t, withCard: false, "out") { self.motion.exit($0, from: from, size: size) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + t) { [self] in
            layer.removeFromSuperlayer(); card.removeFromSuperview(); done()
        }
    }
}

final class Stage {
    private let panel = StagePanel()
    private var act: Act?
    private var live = 0
    /// 图形和底板颜色太接近、拆开会残缺的图标
    static let keepWhole: Set<String> = ["Preview.app"]
    var windowNumber: Int { panel.windowNumber }
    private var cache: [String: Sculpture] = [:]

    var current: DockItem? { act?.item }

    func sculpture(for item: DockItem) -> Sculpture {
        let dark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let key = (item.url?.path ?? item.title) + (dark ? "#d" : "#l")
        if let s = cache[key] { return s }
        let img = item.subrole == "AXTrashDockItem" ? NSImage(named: NSImage.trashFullName)! : NSWorkspace.shared.icon(forFile: item.url?.path ?? "/")
        let s = Sculptor.sculpt(img, keepWhole: Stage.keepWhole.contains(item.url?.lastPathComponent ?? ""))
        cache[key] = s
        return s
    }
    func clearCache() { cache = [:] }

    /// 会自己换 Dock 图标的第三方应用，拿不到它当前的样子，原位盖上去会换脸，所以平时不动
    func canNudge(_ item: DockItem) -> Bool {
        guard let u = item.url, let b = Bundle(url: u) else { return true }
        return b.infoDictionary?["NSDockTilePlugIn"] == nil || u.path.hasPrefix("/System/")
    }
    var mode: Mode? { act?.mode }

    func show(_ item: DockItem, mode: Mode = .full, intro given: Intro? = nil, mood: Mood? = nil, from: CGPoint? = nil, pointer: @escaping () -> CGPoint = { NSEvent.mouseLocation }) {
        if mode == .nudge, !canNudge(item) { hide(); return }
        let art = sculpture(for: item), f = item.frame
        guard let screen = NSScreen.screens.first(where: { $0.frame.insetBy(dx: -4, dy: -4).contains(CGPoint(x: f.midX, y: f.midY)) }) else { return }
        hide(now: mode != .nudge || current.map { CFEqual($0.element, item.element) } == true)   // 同一个图标换档时不能叠着收
        if panel.frame != screen.frame { panel.setFrame(screen.frame, display: true) }
        panel.orderFrontRegardless()
        var intro = given ?? Intros.make(item)
        if let mood { intro.mood = mood }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        let a = Act(item: item, art: art, intro: intro, in: panel.contentView!, frame: screen.frame, scale: screen.backingScaleFactor, mode: mode, from: from, pointer: pointer)
        a.enter()
        CATransaction.commit()
        act = a; live += 1
    }
    func hide(now: Bool = false) {
        guard let a = act else { return }
        act = nil
        a.exit(now: now) { [self] in live -= 1; if live == 0 { panel.orderOut(nil) } }
    }
}

import AppKit
import QuartzCore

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

/// 两档动作：图标里轻轻动、跳出来完整表演
enum Mode { case nudge, full }

/// 一个图标的一次出场：每一帧问 Show 要画面，放到图标上，跟着 Dock 走
final class Act: NSObject {
    /// Dock 滑动时读到的图标位置比屏幕上晚一点，按速度往前补这么多帧
    private static let lead = 0.5
    let item: DockItem, intro: Intro
    /// 指针离开了图标
    var onLeave: (() -> Void)?
    private(set) var mode = Mode.nudge
    private let show: Show, painter: Painter, canvas: CAMetalLayer, view: NSView, scale: CGFloat, dark: Bool
    private let origin: CGPoint, pointer: () -> CGPoint
    private let calm = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    private var card: Card?, plate: CALayer?, link: CADisplayLink?, moves: Any?, done: (() -> Void)?
    private var clock = 0.0, up = 0.0, gone: Double?, spot: CGRect, idle = false, live = false
    private let known: Bool

    /// origin 是 view 左下角在屏幕上的位置；plate 是图标原图，图标不在真实 Dock 里时由自己画出来
    init(_ item: DockItem, _ cast: Cast, _ intro: Intro, news: Int = 0, in view: NSView, origin: CGPoint, scale: CGFloat, dark: Bool, painter: Painter,
         plate image: CGImage? = nil, from: CGPoint? = nil, pointer: @escaping () -> CGPoint = { NSEvent.mouseLocation }) {
        self.item = item; self.intro = intro; self.view = view; self.origin = origin; self.scale = scale; self.dark = dark; self.painter = painter; self.pointer = pointer
        spot = item.frame; known = Look.known(item)
        let icon = Act.iconRect(spot.offsetBy(dx: -origin.x, dy: -origin.y)), p = from.map { SIMD2(Float(($0.x - origin.x - icon.midX) / icon.width), Float(($0.y - origin.y - icon.midY) / icon.width)) }
        show = Show(cast, mood: intro.mood, news: news, side: item.title.unicodeScalars.reduce(0) { $0 + Int($1.value) } % 2 == 0 ? 1 : -1,
                    icon: icon, badge: item.badge?.count ?? 0, scale: scale, from: p ?? SIMD2(0, 0.4))
        canvas = painter.layer(scale: scale); canvas.zPosition = 10
        super.init()
        show.covers = known
        if let image { let l = CALayer(); l.contents = image; l.minificationFilter = .trilinear; l.frame = icon; view.layer!.addSublayer(l); plate = l }
        view.layer!.addSublayer(canvas)
        cover(around: icon)
    }

    // MARK: 摆放

    /// Dock 项的区域四周有留白，图标在正中，边长比短边小 2，并对齐到整点（和真实截图逐像素比对得出）
    static func iconRect(_ f: CGRect) -> CGRect {
        let s = (min(f.width, f.height) - 2).rounded()
        return CGRect(x: f.minX.rounded() + ((f.width.rounded() - s) / 2).rounded(.down), y: f.maxY.rounded() - ((f.height.rounded() - s) / 2).rounded(.down) - s, width: s, height: s)
    }

    /// 画布只有用到的那么大
    private func cover(_ r: CGRect) {
        let r = r.integral; guard r != canvas.frame else { return }
        canvas.frame = r; canvas.drawableSize = CGSize(width: r.width * scale, height: r.height * scale); show.origin = r.origin
    }
    private func cover(around icon: CGRect) { cover(icon.insetBy(dx: -icon.width * 0.36, dy: -icon.width * 0.36)) }

    /// 卡片贴着图标，图形站在卡片上。返回场地和要用到的范围
    private func stand(_ card: Card, _ f: CGRect, toward side: CGPoint) -> (Ground, CGRect) {
        let b = view.bounds, s = card.frame.size, relief = show.cast.art.relief, icon = show.icon
        var c = side.x == 0 ? CGPoint(x: f.maxX + 8, y: f.midY - s.height/2) : side.x == 1 ? CGPoint(x: f.minX - 8 - s.width, y: f.midY - s.height/2) : CGPoint(x: f.midX - s.width/2, y: f.maxY + 4)
        c.x = min(max(c.x, 10), b.width - s.width - 10).rounded(); c.y = min(max(c.y, 10), b.height - s.height - 200).rounded()
        card.setFrameOrigin(c); card.pivot = CGPoint(x: min(max(icon.midX - c.x, 0), s.width), y: min(max(icon.midY - c.y, 0), s.height))      // 从图标那边长出来
        // 站在卡片正中。图标挨着屏幕边时，往里让一点，两边的道具和分身才不会被切掉
        let floor = c.y + s.height, reach: CGFloat = show.cast.kind == .clones ? 124 : show.cast.tokens.isEmpty ? 0 : 104
        let peak = CGPoint(x: min(max(c.x + s.width/2, reach), b.width - reach), y: floor + CGFloat(Show.size * (relief.rim - relief.foot)) - 1)
        // 头顶的道具、两边的分身、抖落的灰、落在卡片上的珠子，直到屏幕边缘（Dock 滑走时图形会追过去）
        let all = [CGRect(x: peak.x - 128, y: floor - 24, width: 256, height: peak.y - floor + 160), CGRect(x: icon.midX - 92, y: icon.minY - 14, width: 184, height: 110),
                   CGRect(x: c.x, y: floor - 10, width: s.width, height: 60), CGRect(x: side.x == 0 ? 0 : side.x == 1 ? b.width - 1 : icon.midX, y: side.y == 0 ? 0 : icon.midY, width: 1, height: 1)]
        return (Ground(peak: peak, floor: floor, span: c.x...(c.x + s.width)), all.dropFirst().reduce(all[0]) { $0.union($1) }.intersection(b))
    }

    // MARK: 演

    /// 图标里轻轻动。byHand：不跟着屏幕刷新走，由调用方一步一步往前推，录演示时用
    func enter(byHand: Bool = false) {
        guard !calm else { return }
        live = true; if byHand { return }
        link = view.displayLink(target: self, selector: #selector(tick)); link!.add(to: .main, forMode: .common)
        // 停稳后不再刷新，鼠标再动才醒
        moves = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { [weak self] _ in self?.wake() }
    }

    func brace(_ on: Bool) { show.brace(on); if on { wake() } }

    /// 从图标里跳出来
    func launch() {
        guard mode == .nudge else { return }
        mode = .full
        let f = spot.offsetBy(dx: -origin.x, dy: -origin.y), side = f.midY <= 90 ? CGPoint(x: 0.5, y: 0) : CGPoint(x: f.midX < view.bounds.width / 2 ? 0 : 1, y: 0.5)
        let c = Card(intro, dark: dark), (ground, area) = stand(c, f, toward: side)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        view.addSubview(c); card = c; cover(area)
        if calm {       // 不要动效：站在那里淡入
            show.covers = false; show.appear(on: ground); paint(0); c.pose(9)
            for l in [canvas, c.layer!] { fade(l, 0, 1, 0.2) }
        } else { show.launch(on: ground); paint(0); wake() }
        CATransaction.commit()
    }

    /// now：点击时立刻让开；平时鼠标离开后把动作收完
    func exit(now: Bool = false, done: @escaping () -> Void) {
        self.done = done
        if calm, mode == .full { for l in [canvas, card!.layer!] { fade(l, 1, 0, 0.15) }; DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) { self.finish() } }
        else if !live || now && mode == .nudge { finish() }
        else { show.leave(); gone = 0; wake() }
    }

    func wake() { if idle { idle = false; link?.preferredFrameRateRange = .default } }

    private func fade(_ l: CALayer, _ a: Float, _ b: Float, _ d: Double) {
        let f = CABasicAnimation(keyPath: "opacity"); f.fromValue = a; f.toValue = b; f.duration = d; f.fillMode = .forwards; f.isRemovedOnCompletion = false; l.add(f, forKey: "fade")
    }

    private func finish() {
        link?.invalidate(); link = nil
        if let m = moves { NSEvent.removeMonitor(m); moves = nil }
        canvas.removeFromSuperlayer(); plate?.removeFromSuperlayer(); card?.removeFromSuperview()
        let d = done; done = nil; d?()
    }

    /// 画布挪动或变大之后要在同一次事务里重画，否则旧画面会被拉伸着闪一下
    private func paint(_ dt: Double) {
        let p = pointer()
        painter.paint(show.step(dt, pointer: gone == nil ? CGPoint(x: p.x - origin.x, y: p.y - origin.y) : nil), on: canvas)
    }

    @objc private func tick(_ l: CADisplayLink) {
        let dt = clock == 0 ? 1.0/60 : min(max(l.targetTimestamp - clock, 1.0/480), 1.0/30); clock = l.targetTimestamp; advance(dt)
    }

    func advance(_ dt: Double) {
        let f = item.frame, dx = f.minX - spot.minX, dy = f.minY - spot.minY
        if gone == nil, !f.holds(pointer()) { onLeave?() }
        if idle { if f == spot { return }; wake() }
        // Dock 滑动、放大或重排时图标会挪位置。图形还在图标里就先让开，露出真图标，慢下来再盖上；
        // 图形在外面时一直盖着凹槽，否则会有两个
        show.covers = known && (mode == .full || max(abs(dx), abs(dy), abs(f.width - spot.width), abs(f.height - spot.height)) < 1.5)
        spot = f; show.icon = Act.iconRect(f.offsetBy(dx: dx * Act.lead - origin.x, dy: dy * Act.lead - origin.y))
        CATransaction.begin(); CATransaction.setDisableActions(true)
        if mode == .nudge { cover(around: show.icon) }
        paint(dt)
        if show.phase == .stage { up = show.time }
        gone = gone.map { $0 + dt }
        card?.pose(up, gone: gone, press: CGFloat(show.pose.press))
        CATransaction.commit()
        if show.phase == .done { finish() }
        else if show.resting { idle = true; link?.preferredFrameRateRange = CAFrameRateRange(minimum: 5, maximum: 15, preferred: 10) }     // 只留意 Dock 有没有挪
    }
}

final class Stage {
    /// 指针离开了正在动的图标
    var onLeave: (() -> Void)?
    private let panel = StagePanel(), maker = DispatchQueue(label: "art", qos: .userInitiated)      // 图标一个一个拆
    private var act: Act?, leaving: [Act] = [], arts: [(key: String, art: Art)] = []

    var current: DockItem? { act?.item }
    var mode: Mode? { act?.mode }
    /// 上一场还没收完
    func leaving(_ item: DockItem) -> Bool { leaving.contains { $0.item == item } }
    static var dark: Bool { NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua }

    /// 指针刚落到图标上就先拆着，真停稳时已经备好
    func warm(_ item: DockItem) {
        let look = NSApp.effectiveAppearance, dark = Stage.dark
        maker.async { [self] in look.performAsCurrentDrawingAppearance { _ = art(item, dark) } }
    }

    /// 在后台备好介绍和材料：拆图标要几十毫秒，不能卡住正在动的画面
    func prepare(_ item: DockItem, mood: Mood? = nil, _ then: @escaping (Intro, Cast?) -> Void) {
        let look = NSApp.effectiveAppearance, dark = Stage.dark
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            var art: Art?, intro: Intro!
            DispatchQueue.concurrentPerform(iterations: 2) { i in
                if i == 0 { intro = Intros.make(item) } else { maker.sync { look.performAsCurrentDrawingAppearance { art = self.art(item, dark) } } }
            }
            if let mood { intro.mood = mood }
            let act = Intros.act(item), cast = art.map { Cast($0, kind: act.kind, props: act.props, asleep: intro.mood.asleep, dark: dark, Painter.shared!) }
            DispatchQueue.main.async { then(intro, cast) }
        }
    }
    private func art(_ item: DockItem, _ dark: Bool) -> Art? {
        guard let p = Painter.shared else { return nil }
        let look = Look.source(item), key = "\(item.url?.path ?? item.title) \(dark) \(look)"      // 换了样子就重新拆
        let a = arts.first { $0.key == key }?.art ?? Art(Look.image(item, look), p)
        arts.removeAll { $0.key == key }; arts.append((key, a)); if arts.count > 6 { arts.removeFirst() }       // 只留最近几个
        return a
    }

    func show(_ item: DockItem, _ cast: Cast, _ intro: Intro, mode: Mode = .full, news: Int = 0, plate: CGImage? = nil, from: CGPoint? = nil, pointer: @escaping () -> CGPoint = { NSEvent.mouseLocation }) {
        let f = item.frame
        guard let painter = Painter.shared, let screen = NSScreen.screens.first(where: { $0.frame.insetBy(dx: -4, dy: -4).contains(CGPoint(x: f.midX, y: f.midY)) }) else { return }
        hide()
        if panel.frame != screen.frame { panel.setFrame(screen.frame, display: true) }
        panel.orderFrontRegardless()
        let a = Act(item, cast, intro, news: news, in: panel.contentView!, origin: screen.frame.origin, scale: screen.backingScaleFactor, dark: Stage.dark, painter: painter, plate: plate, from: from, pointer: pointer)
        a.onLeave = { [weak self] in self?.onLeave?() }
        act = a; a.enter(); if mode == .full { a.launch() }
    }
    func brace(_ on: Bool) { act?.brace(on) }
    func launch() { act?.launch() }
    func hide(now: Bool = false) {
        guard let a = act else { return }
        act = nil; leaving.append(a)
        a.exit(now: now) { [self] in leaving.removeAll { $0 === a }; if leaving.isEmpty, act == nil { panel.orderOut(nil) } }
    }
}

import CoreGraphics
import Foundation
import simd

/// 站出来以后的场地。单位 pt，和画布所在的视图同一个坐标系
struct Ground {
    var peak: CGPoint, floor: CGFloat, span: ClosedRange<CGFloat>       // 站位的中心、卡片上沿、卡片左右边界
}

/// 一个图标从被碰到到收场的全过程。只管算这一刻画什么，不管怎么上屏。
/// 图标里轻轻动 → 蹲下 → 站出来 → 扎回去 → 在图标里弹一下收平
final class Show {
    enum Phase { case perch, brace, stage, leave, settle, done }
    static let size: Float = 116
    /// 玻璃有多浓。刚离开图标时不透，长大了才透；整块的图标是一幅画，透多了看不清
    static func body(_ c: Cast, _ grown: Float) -> Float { c.glass ? 1 - 0.14 * (c.art.puppet.whole ? 0.3 : 1) * grown : 1 }
    let cast: Cast, spirit: Spirit
    /// 图标此刻的位置；画布左下角的位置。Dock 滑动时由外面更新
    var icon: CGRect, origin = CGPoint.zero
    /// 要不要盖住 Dock 自己画的图标。说不准它长什么样时不盖，图形从它前面冒出来，回去时淡掉
    var covers = true
    private(set) var phase = Phase.perch, time = 0.0, pose = Pose()     // time：这一段演了多久
    private var ground: Ground?, motion: Motion?, props: Props?, from = Pose(), left = 0.0, looked = 0      // left：演到哪一刻收场
    private let mood: Mood, side: Float, scale: Float, badge: Int
    private var art: Art { cast.art }

    /// news：比上次多了几条未读；badge：角标有几个字，0 表示没有；from：指针从哪边来
    init(_ cast: Cast, mood: Mood, news: Int = 0, side: Float, icon: CGRect, badge: Int = 0, scale: CGFloat, from: SIMD2<Float>) {
        self.cast = cast; self.mood = mood; self.side = side; self.icon = icon; self.badge = badge; self.scale = Float(scale)
        var m = mood; m.alerts = news; spirit = Spirit(cast.art.puppet, from: from, mood: m)
    }

    /// 已经停稳，不用再刷新
    var resting: Bool {
        switch phase {
        case .perch: return spirit.settled(away: false)
        case .stage: return time > props?.end ?? 0 && mood.load <= 0.5 && spirit.settled(away: false)
        case .done: return true
        default: return false
        }
    }
    /// 站在外面
    var out: Bool { phase == .stage || phase == .leave }

    func brace(_ on: Bool) { if phase == .perch { spirit.bracing = on } }
    func launch(on g: Ground) { guard phase == .perch else { return }; ground = g; spirit.bracing = true; phase = .brace; time = 0 }
    /// 不要动效时：直接站着
    func appear(on g: Ground) { ground = g; emerge(at: Motion.entry) }
    func leave() {
        switch phase {
        case .perch, .brace: spirit.bracing = false; phase = .settle; time = 0
        case .stage: from = pose; from.turn = remainder(from.turn, 2 * .pi); from.wheel = remainder(from.wheel, 2 * .pi / Float(art.puppet.turns)); left = time; phase = .leave; time = 0
        default: break
        }
    }

    private func emerge(at t: Double) {
        guard let g = ground else { return }
        phase = .stage; time = t; spirit.bracing = false; spirit.standing = true
        let m = Motion(home: home, homeSize: Float(icon.width) / Show.size, kind: cast.kind, mood: mood, side: side); motion = m
        let p = SIMD2(Float(g.peak.x), Float(g.peak.y))
        props = Props(cast: cast, motion: m, peak: p, home: p + home, floor: Float(g.floor), span: Float(g.span.lowerBound)...Float(g.span.upperBound),
                      size: Show.size, px: { [origin, scale] in SIMD2($0.x - Float(origin.x), $0.y - Float(origin.y)) * scale }, scale: scale)
    }

    /// pointer：鼠标位置，和 icon 同一个坐标系；nil 表示已经离开
    func step(_ dt: Double, pointer: CGPoint?) -> [Stroke] {
        time += dt
        switch phase {
        case .brace where time >= Motion.crouch && spirit.crouch > 0.8: emerge(at: 0)
        case .leave where time >= Motion.leave: phase = .settle; time = 0; spirit.land()
        case .settle where time > 0.12 && spirit.settled(away: true) || time > 0.8: phase = .done
        default: break
        }
        switch phase {
        case .done: return []
        case .settle: spirit.step(Float(dt), pointer: nil); return seated()
        case .leave:
            pose = motion!.exit(time, from: from, home: home); spirit.vigor = 0; spirit.step(Float(dt), pointer: .zero)
            let k = 1 - Motion.ease(time, 0, 0.16)      // 身边的东西和卡片一起淡掉
            return [pit(1)] + (k > 0 ? around(left + time).map { $0.faded(k) } : []) + [statue()]
        case .stage:
            guard let m = motion, let g = ground else { return [] }
            let A = Motion.act, idle = time - Motion.entry
            pose = idle > 0 && (mood.alerts > 0 || mood.asleep) ? m.idle(min(idle, Motion.loop)) : m.enter(min(time, Motion.entry))
            if mood.load > 0.5, m.kind == .windmill { pose.wheel = -side * Float(time * 6) }      // 忙的时候停不下来
            spirit.vigor = m.vigor(time)
            // 先看掏出来的东西，再看鼠标
            var look = pointer.map { unit($0, CGRect(x: g.peak.x - 58, y: g.peak.y - 58, width: 116, height: 116)) * 0.5 }
            if art.puppet.move == .blink {
                if time < A { look = .zero } else if time < Motion.fold - 0.3 { look = [SIMD2(-0.5, 0.4), SIMD2(0, 0.5), SIMD2(0.5, 0.4)][min(Int((time - A) / 0.55), 2)] }
                for (n, at) in [Motion.land + 0.12, Motion.fold - 0.25].enumerated() where time > at && looked == n { looked = n + 1; spirit.blink() }
            }
            spirit.step(Float(dt), pointer: look ?? .zero)
            return [pit(1)] + around(time) + [statue()]
        default: spirit.step(Float(dt), pointer: pointer.map { unit($0, icon) }); return seated()
        }
    }

    private func unit(_ p: CGPoint, _ r: CGRect) -> SIMD2<Float> { SIMD2(Float((p.x - r.midX) / r.width), Float((p.y - r.midY) / r.height)) }
    private func place(_ p: SIMD2<Float>, _ size: Float, _ reach: Float) -> SIMD4<Float> { SIMD4((p.x - Float(origin.x)) * scale, (p.y - Float(origin.y)) * scale, size * scale, reach) }
    /// 图标相对站位在哪
    private var home: SIMD2<Float> { ground.map { SIMD2(Float(icon.midX - $0.peak.x), Float(icon.midY - $0.peak.y)) } ?? .zero }

    private func onIcon(_ reach: Float) -> Scene {
        var s = Scene(); s.place = place(SIMD2(Float(icon.midX), Float(icon.midY)), Float(icon.width), reach)
        if badge > 0 {      // 角标贴着右上角，给它留个口子。尺寸从真实 Dock 的录像里量得，单位是图标宽度
            let w = Float(badge - 1) * 0.077; s.badge = SIMD4(0.308 - w, 0.329, w, 0.195)
        }
        return s
    }
    /// 还在图标里。整块图标压扁或跳起时会露出 Dock 画的原图标，用凹槽挡住
    private func seated() -> [Stroke] {
        guard covers else { return [] }
        let k = Motion.ease(Double(max(spirit.crouch, spirit.hop)), 0.06, 0.3)       // 图形开始变透明之前，凹槽先收完
        return art.puppet.whole && k > 0 ? [pit(k), inlay()] : [inlay()]
    }
    private func inlay() -> Stroke {
        var s = onIcon(0.68); let h = max(spirit.lift.x.x, abs(spirit.crouch) * 1.5)
        // 刚浮起来的一瞬间从透明过渡，和 Dock 自己画的图标之间看不出切换
        s.alpha = phase == .settle || phase == .perch && time < 0.3 ? min(1, max(0, h * 15)) : 1
        s.light.w = min(1, max(0, spirit.lift.x.x * 1.1)); s.shadow = s.light.w
        return .inlay(s, art.puppet.limbs(spirit, in: spirit.perch), art.relief)
    }
    private func pit(_ k: Float) -> Stroke {
        guard covers else { return .specks([]) }
        var s = onIcon(0.52); s.pit = k; return .inlay(s, [], art.relief)
    }
    private func statue() -> Stroke {
        guard let g = ground, let m = motion else { return .specks([]) }
        var s = Scene(); let grown = min(1, max(0, (pose.size - m.homeSize) / (0.8 - m.homeSize)))
        s.place = place(SIMD2(Float(g.peak.x), Float(g.peak.y)) + pose.at, Show.size * pose.size, art.puppet.splits ? 1.05 : 0.95)       // 侧过来时影子拖得长，会散开的还要多留点地方
        // 刚离开图标时又薄又平，和图标里的样子接得上，长大了才显出厚度和光
        s.rim = art.relief.rim * grown; s.thick = 0.012 + 0.006 * grown; s.boss = 0.006 * grown; s.round = 0.008 + 0.002 * grown; s.body = Show.body(cast, grown); s.shadow = grown
        if !covers { s.alpha = phase == .leave ? 1 - Motion.ease(time, Motion.leave - 0.14, Motion.leave) : Motion.ease(time, 0, 0.1) }
        // 有的图形在图标里偏在一边，站出来以它自己为中心
        let aside = SIMD2(art.relief.mid * grown, 0), pivot = art.puppet.pivot
        var limbs = art.puppet.limbs(spirit, in: pose.matrix(foot: art.relief.foot, pivot: pivot - aside) * .move(-aside.x, 0) * spirit.facing.about(pivot))
        if out, art.puppet.splits, [.burst, .grow, .steps].contains(m.kind) {
            let k = phase == .leave ? 1 - Motion.ease(time, 0, 0.28) : 1        // 散开时被叫回去，边收拢边走
            for (i, b) in art.puppet.comps.enumerated() where i < limbs.count {
                var q = m.part(i, b.at - art.puppet.pivot, phase == .leave ? left : time)
                q = (q.move * k, remainder(q.spin, 2 * .pi) * k, q.grow * k)
                let t = float4x4.move(q.move.x, q.move.y, q.move.z) * float4x4.turn(q.spin, 0, 0, 1).about(b.at)
                limbs[i].inv = t.inverse * limbs[i].inv
                if q.grow != 0 { let h = b.size.y / Float(Puppet.m); limbs[i].grow = SIMD4(Puppet.unit(b.hi).y, h, q.grow * h, min(b.size.x / Float(Puppet.m) / 2, h * (1 + min(q.grow, 0)) / 3)); limbs[i].step *= min(1, 1 + q.grow) }
            }
        }
        return .statue(s, limbs, art.relief)
    }
    private func around(_ t: Double) -> [Stroke] { (props?.behind(t) ?? []) + (ground.map { [.specks([contact($0, t)])] } ?? []) }
    /// 水滴此刻在哪，由卡片摆放。收场时停在离开那一刻，卡片会把它们收回去
    var drops: [Drop] { cast.glass && out ? props?.drops(phase == .stage ? time : left) ?? [] : [] }
    /// 脚下贴着卡片的影子，离得越近越实
    private func contact(_ g: Ground, _ t: Double) -> Speck {
        let up = max(0, pose.at.y + pose.press), k = max(0, 1 - up / 46) * min(1, max(0, Float(t) * 4 - 0.6))
        let p = SIMD2(Float(g.peak.x) + pose.at.x, Float(g.floor) - pose.press - 1), w = 30 + 12 * (1 - k)
        return Speck(.shade, SIMD2((p.x - Float(origin.x)) * scale, (p.y - Float(origin.y)) * scale), SIMD2(w, 4 + 3 * (1 - k)) * scale, (art.tone - art.tone.min()) * 0.4, alpha: 0.30 * k)
    }
}

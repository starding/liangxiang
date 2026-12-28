import Foundation
import simd

/// 站出来以后某一刻的姿态。所有动作都是「时间 → 姿态」的函数。
struct Pose {
    var at = SIMD2<Float>.zero                  // 相对站位，单位 pt
    var size: Float = 1                         // 整体大小
    var wide: Float = 1, tall: Float = 1        // 压扁与拉长，以脚底为支点
    var lean: Float = 0                         // 身体倾斜
    var turn: Float = 0                         // 绕竖轴转身
    var back: Float = 0                         // 后仰
    var wheel: Float = 0                        // 绕自身中心转（风车）
    var press: Float = 0                        // 卡片被踩下去多少

    /// 压扁时变宽，体积不变
    mutating func squash(_ k: Float) { tall *= 1 - k; wide *= 1 / (1 - k).squareRoot() }

    /// foot 是脚底的高度，pivot 是图形中心
    func matrix(foot: Float, pivot: SIMD2<Float>) -> float4x4 {
        (float4x4.scale(wide, tall) * .turn(lean, 0, 0, 1)).about(SIMD2(0, foot)) * .turn(turn, 0, 1, 0) * (.turn(-back, 1, 0, 0) * float4x4.turn(wheel, 0, 0, 1)).about(pivot)
    }
}

/// 每个图标的拿手戏
enum Kind: String {
    case plain, windmill, spout, float   // 蹦跳、风车、喷水、失重
    case burst, grow, steps              // 零件四散再聚拢、逐根长高、接力跳
    case clones, beat, swallow           // 分身、心跳、吞下道具
}

extension Instinct {
    /// 名单里没有的应用，完整表演也按形状来
    var kind: Kind {
        switch self {
        case .grow: return .grow
        case .burst: return .burst
        case .relay: return .steps
        case .spin, .roll: return .windmill
        case .wag, .blink, .flap, .flutter, .tilt: return .plain
        }
    }
}

/// 完整表演的编排。时间从起跳那一刻算起，单位秒。
struct Motion {
    let home: SIMD2<Float>      // Dock 图标相对站位的偏移
    let homeSize: Float
    let kind: Kind, mood: Mood
    let side: Float             // 先向哪边转，不同图标不同

    static let crouch = 0.13, land = 0.54, act = 0.72, fold = 2.75, entry = 3.4, loop = 6.4, leave = 0.42

    static func ease(_ t: Double, _ a: Double, _ b: Double) -> Float { let u = min(max((t-a)/(b-a), 0), 1); return Float(u*u*(3-2*u)) }
    /// 从 0 弹出去再衰减：碰一下之后的余震
    static func ring(_ t: Double, _ speed: Double, _ decay: Double) -> Float { t < 0 ? 0 : Float(exp(-decay*t) * sin(speed*t)) }

    /// 转身：空中没有外力，匀速转；落地时被脚下拉住，带过头一点再收回来
    private static func spin(_ t: Double) -> Float {
        let rest = 0.9, w = (2 * .pi - rest) / land
        if t < land { return Float(w * t) }
        let u = t - land, n = 9.0, z = 0.58, d = n * (1 - z*z).squareRoot()
        return Float(2 * .pi + exp(-z*n*u) * (-rest * cos(d*u) + (w - z*n*rest) / d * sin(d*u)))
    }

    /// 出场：松开下蹲、按重力跃起、落在卡片上、余震
    func enter(_ t: Double) -> Pose {
        var p = Pose(); let e = Motion.ease, L = Motion.land, u = Float(t / L)
        let way = abs(home.x) < 12 ? side : home.x < 0 ? 1 : -1       // 斜着跳时，身子朝去的方向倾
        if t < L {
            let apex: Float = 34, up = apex - home.y, r1 = (2*up).squareRoot(), r2 = (2*apex).squareRoot()
            let g = pow((r1 + r2) / Float(L), 2), v = (2*g*up).squareRoot()
            p.at = SIMD2(home.x * (1 - u), home.y + v*Float(t) - g*Float(t*t)/2)
            p.size = homeSize * 1.03 + (1 - homeSize * 1.03) * (1 - pow(1 - u, 2.3))
            // 越快拉得越长，到顶点恢复原形
            p.squash(Spirit.deep * (1 - e(t, 0, 0.055)) - 0.11 * abs(v - g*Float(t)) / v * e(t, 0.015, 0.08) * (1 - e(t, L - 0.05, L)))
            p.lean = -way * 0.12 * sin(u * .pi)
        }
        p.turn = side * Motion.spin(t)
        let after = t - L, A = Motion.act, F = Motion.fold
        if after >= 0 {
            p.squash(0.17 * Motion.ring(after, 17, 8.5))
            p.lean = way * 0.05 * Motion.ring(after, 10, 5)
            p.press = 7 * Motion.ring(after, 17, 9)
            p.at.y = -p.press
        }
        // 掏出道具时一顿一顿，收回时咽一下
        for k in 0..<3 { p.squash(0.05 * Motion.ring(t - A - 0.09*Double(k), 24, 12)) }
        p.squash(-0.09 * Motion.ring(t - F - 0.2, 17, 9))
        switch kind {
        case .windmill:
            let whirl = Double(2 + min(5, Int(mood.load * 4)))   // 越忙转得越快
            p.wheel = -side * Float(whirl * 2 * .pi * (1 - exp(-1.9 * t)) / (1 - exp(-1.9 * Motion.entry)))
        case .beat:
            for k in 0..<3 { let b = t - A - 0.1 - Double(k) * 0.62; p.size += 0.12 * max(0, Motion.ring(b, 20, 9)) + 0.08 * max(0, Motion.ring(b - 0.2, 20, 9)) }
        case .float:
            let k = e(t, A, A + 0.8) * (1 - e(t, F, Motion.entry - 0.1))
            p.at.y += 46 * k; p.wheel = side * 2 * .pi * e(t, A + 0.1, F + 0.3); p.turn += 0.5 * k * Float(sin((t - A) * 2.2))
        case .spout:
            p.lean += side * 0.14 * (e(t, A, A + 0.3) - e(t, F - 0.3, F + 0.2)); p.squash(-0.06 * (e(t, A + 0.15, A + 0.35) - e(t, F - 0.3, F)))
        case .swallow:
            for k in 0..<3 { p.squash(0.13 * Motion.ring(t - A - 0.75 - 0.3*Double(k), 20, 10)) }
        case .burst: let k = max(0, scatter(t)); p.at.y += 18 * k; p.back = 0.8 * k      // 抬起来往后仰，绕圈时不挡卡片上的字
        case .plain, .grow, .steps, .clones: break
        }
        return p
    }

    /// 零件散开多少，出去和回来都略微过头
    private func scatter(_ t: Double) -> Float {
        let A = Motion.act, F = Motion.fold
        return 0.8 * Motion.ease(t, A, A + 0.3) * (1 - Motion.ease(t, F - 0.3, F + 0.1)) + 0.07 * Motion.ring(t - A - 0.25, 13, 6) - 0.08 * Motion.ring(t - F - 0.08, 16, 9)
    }

    /// 零件的动作，i 从左到右；o 是它相对中心的位置
    func part(_ i: Int, _ o: SIMD2<Float>, _ t: Double) -> (move: SIMD3<Float>, spin: Float, grow: Float) {
        let e = Motion.ease, A = Motion.act, F = Motion.fold
        switch kind {
        case .burst:        // 散开成一圈，绕着走一圈，再收回来
            let k = scatter(t), a = side * 2 * .pi * e(t, A + 0.05, F + 0.05), r = o * (1 + k)
            return (SIMD3(r.x * cos(a) - r.y * sin(a) - o.x, r.x * sin(a) + r.y * cos(a) - o.y, 0.12 * k * Float(sin(t * 5 + Double(i) * 1.7))), a, 0)
        case .grow:         // 先缩到底，再像行情一样逐根长高、起伏、归位
            let d = Double(i) * 0.09, down = e(t, A - 0.1, A + 0.08) - e(t, A + 0.12 + d, A + 0.42 + d)
            let live = e(t, A + 0.5 + d, A + 0.8 + d) * (1 - e(t, F, F + 0.35))
            return (.zero, 0, -0.85 * down + 0.16 * Motion.ring(t - A - 0.38 - d, 15, 7) + 0.26 * live * Float(sin(t * 5.5 + Double(i) * 2.1)))
        case .steps:        // 从左到右接力跳两轮
            var y: Float = 0
            for round in 0..<2 { let u = Float((t - A - Double(round) * 0.95 - Double(i) * 0.11) / 0.38); if u > 0, u < 1 { y += 4*u*(1-u) * 0.17 } }
            return (SIMD3(0, y, y * 0.3), 0, 0)
        default: return (.zero, 0, 0)
        }
    }

    /// 完整表演里的劲头：扑腾着上来，站稳后亮一手，然后静下来
    func vigor(_ t: Double) -> Float {
        let e = Motion.ease, L = Motion.land, A = Motion.act
        return max(e(t, 0, 0.06) * (1 - e(t, L - 0.08, L + 0.1)), 0.9 * e(t, A + 0.1, A + 0.3) * (1 - e(t, A + 1.1, A + 1.5)))
    }

    /// 站定后只有两种情况还动：有事找你，或者没运行在打盹。演一轮就停
    func idle(_ t: Double) -> Pose {
        var p = Pose(); let P = Motion.loop, e = Motion.ease
        if mood.alerts > 0 {        // 跳几下催你，跳的次数就是条数（最多 5）
            for k in 0..<min(mood.alerts, 5) {
                let s = 0.4 + Double(k) * 0.42, u = Float((t - s) / 0.3)
                if u > 0, u < 1 { p.at.y += 4*u*(1-u) * 18; p.squash(-0.05 * abs(1 - 2*u)) }
                p.squash(0.12 * Motion.ring(t - s - 0.3, 20, 10)); p.press += 3.5 * Motion.ring(t - s - 0.3, 20, 10)
            }
            p.at.y -= p.press
        } else if mood.asleep {     // 歪着睡着，头一点一点
            let nap = e(t, 0.1, 1.4), slow = nap * (1 - e(t, P - 1.5, P))
            p.lean = side * (0.24 * nap + 0.04 * slow * Float(sin(2 * .pi * t / 2.1)))
            p.squash(0.08 * nap + 0.03 * slow * Float(sin(2 * .pi * t / 2.1 + 1)))
            p.turn = -side * 0.35 * nap
        }
        return p
    }

    /// 回家：微微上提，转着身子扎进凹槽。from 是收场那一刻的姿态，home 是图标此刻的位置（Dock 可能在滑动）
    func exit(_ t: Double, from s: Pose, home: SIMD2<Float>) -> Pose {
        var p = s; let u = Float(min(t / Motion.leave, 1)), fall = max(0, (u - 0.24) / 0.76), k = fall * fall * (0.35 + 0.65 * fall)
        p.at = s.at + (home - s.at) * k + SIMD2(0, 12 * sin(min(1, u / 0.6) * .pi) * (1 - k))
        p.size = s.size + (homeSize * 1.04 - s.size) * k
        p.wide = 1 + (s.wide - 1) * (1 - u); p.tall = 1 + (s.tall - 1) * (1 - u); p.lean = s.lean * (1 - u); p.back = s.back * (1 - u); p.press = s.press * (1 - u)
        p.squash(0.05 * sin(min(u / 0.24, 1) * .pi) - 0.13 * sin(fall * .pi))
        let whole: Float = s.turn * side > 0.5 ? 0 : -side * 2 * .pi         // 转一圈回去；半空里还没转完的，倒着转回来就行
        p.turn = s.turn + (whole - s.turn) * Motion.ease(Double(u), 0.06, 0.97)
        p.wheel = s.wheel * (1 - Motion.ease(Double(u), 0, 0.9))
        return p
    }
}

import AppKit

/// 某一时刻的姿态。所有动作都写成「时间 → 姿态」的函数，再采样成关键帧。
struct Pose {
    var x: CGFloat = 0, y: CGFloat = 0          // 相对站位
    var size: CGFloat = 1                       // 整体大小
    var sx: CGFloat = 1, sy: CGFloat = 1        // 压扁与拉长，以脚底为支点
    var lean: CGFloat = 0                       // 身体倾斜
    var turn: CGFloat = 0                       // 绕竖轴转身
    var wheel: CGFloat = 0                      // 绕自身中心转（风车）
    var card: CGFloat = 0                       // 卡片被踩时的位移

    /// 压扁时变宽，体积不变
    mutating func squash(_ k: CGFloat) { sy *= 1 - k; sx *= 1 / (1 - k).squareRoot() }
}

/// 每个图标的拿手戏
enum Kind: String {
    case plain, windmill, spout, float   // 蹦跳、风车、喷水、失重
    case burst, grow, steps              // 零件四散再聚拢、逐根长高、接力跳
    case clones, beat, swallow           // 分身、心跳、吞下道具
}

/// 零件相对原位的姿态
struct PartPose { var x: CGFloat = 0, y: CGFloat = 0, z: CGFloat = 0, sx: CGFloat = 1, sy: CGFloat = 1, spin: CGFloat = 0 }

struct Motion {
    let home: CGPoint      // Dock 图标相对站位的偏移
    let homeSize: CGFloat
    let kind: Kind
    let mood: Mood
    let side: CGFloat      // 先向哪边转，不同图标不同

    static let crouch = 0.13, flight = 0.56
    static let land = crouch + flight
    static let nudge = 0.55, peek = 1.1, entry = 3.5, act = 0.84, fold = 2.85, loop = 6.4, leave = 0.4

    static func ease(_ t: Double, _ a: Double, _ b: Double) -> CGFloat { let u = min(max((t-a)/(b-a), 0), 1); return CGFloat(u*u*(3-2*u)) }
    static func ring(_ t: Double, _ speed: Double, _ decay: Double) -> CGFloat { t < 0 ? 0 : CGFloat(exp(-decay*t) * sin(speed*t)) }

    /// 平时悬停：不离开图标，只在原位动一下。首尾都是原样。
    func nudge(_ t: Double, symmetry k: Int, whole: Bool) -> Pose {
        var p = Pose(); p.size = homeSize
        let D = Motion.nudge, e = Motion.ease, bump = CGFloat(sin(.pi * min(1, t / D)))
        let sway = CGFloat(sin(2 * .pi * t / D)) * bump
        if whole { p.size *= 1 + 0.05 * bump; return p }       // 拆不开的只能盖着原图标微微鼓一下
        switch kind {
        case .windmill: p.wheel = k > 0 ? -side * 2 * .pi / CGFloat(k) * e(t, 0, D * 0.9) : -side * 0.4 * sway
        case .spout: p.lean = side * 0.2 * sway
        case .float: p.y = 3 * bump; p.lean = side * 0.1 * sway
        case .beat: p.size *= 1 + 0.13 * CGFloat(max(0, sin(.pi * t / 0.24)) * (t < 0.24 ? 1 : 0) + max(0, sin(.pi * (t - 0.26) / 0.24)) * (t > 0.26 && t < 0.5 ? 0.6 : 0))
        case .swallow: p.squash(0.12 * sway)
        case .clones: p.turn = side * 0.7 * sway
        case .plain: p.turn = side * 0.55 * bump; p.lean = -side * 0.05 * bump
        case .burst, .grow, .steps: break                       // 由零件来动
        }
        return p
    }
    func nudgePart(_ i: Int, _ n: Int, at o: CGPoint, _ t: Double) -> PartPose {
        var p = PartPose()
        let D = Motion.nudge, bump = CGFloat(sin(.pi * min(1, t / D)))
        let u = min(max((t - Double(i) * (D - 0.26) / Double(max(1, n - 1))) / 0.26, 0), 1), hop = CGFloat(sin(.pi * u))
        switch kind {
        case .burst: p.x = o.x * 0.17 * bump; p.y = o.y * 0.17 * bump
        case .grow: p.sy = 1 + 0.16 * hop
        case .steps: p.y = 8 * hop
        default: break
        }
        return p
    }

    /// 有新情况：从牌子后面冒出半个身子，左右看一眼就停住
    func peek(_ t: Double) -> Pose {
        var p = Pose(); p.size = Motion.peekSize
        p.y = -Motion.peekDrop * CGFloat(exp(-9 * t) * cos(9 * t)) * (1 - Motion.ease(t, 0.7, 0.9))
        p.turn = side * 0.5 * (Motion.ease(t, 0.3, 0.5) - Motion.ease(t, 0.85, Motion.peek))
        p.lean = -side * 0.12 * (Motion.ease(t, 0.15, 0.45))
        return p
    }
    static let peekSize: CGFloat = 0.5, peekDrop: CGFloat = 46

    /// 出场：下蹲蓄力 → 按重力跃起 → 转身 → 落在卡片上 → 余震
    func enter(_ t: Double) -> Pose {
        var p = Pose()
        let c = Motion.crouch, L = Motion.land
        if t < c {
            p.x = home.x; p.y = home.y; p.size = homeSize
            p.squash(0.24 * Motion.ease(t, 0, c))
            return p
        }
        if t < L {
            let u = t - c, apex: CGFloat = 40
            let up = apex - home.y, r1 = (2*up).squareRoot(), r2 = (2*apex).squareRoot()
            let g = pow((r1 + r2) / CGFloat(Motion.flight), 2), v = (2*g*up).squareRoot()
            p.y = home.y + v*CGFloat(u) - g*CGFloat(u*u)/2
            let k = CGFloat(u / Motion.flight)
            p.x = home.x * (1 - k)
            p.size = homeSize + (1 - homeSize) * Motion.ease(u, 0, Motion.flight * 0.62)
            // 速度越快拉得越长，到顶点恢复原形
            let speed = abs(v - g*CGFloat(u)) / v
            p.squash(-0.2 * speed * min(1, k*8) - 0.24 * -(1 - min(1, k*8)))
            p.lean = -side * 0.2 * sin(k * .pi)
        }
        let after = t - L
        // 转身跨过落地，惯性带过头再收回来
        let spin = Motion.ease(t, c + 0.02, L + 0.05)
        p.turn = side * (2 * .pi * spin + 0.4 * Motion.ring(t - L - 0.02, 8, 4.2))
        if after >= 0 {
            p.squash(0.36 * Motion.ring(after, 19, 7.5))
            p.lean = side * 0.1 * Motion.ring(after, 11, 4.5)
            p.card = -9 * Motion.ring(after, 21, 8)
            p.y = p.card
        }
        let e = Motion.ease, A = Motion.act, F = Motion.fold
        // 掏出道具时一顿一顿，收回时咽一下
        if t > A { for k in 0..<3 { p.squash(0.07 * Motion.ring(t - A - 0.09*Double(k), 24, 12)) } }
        if t > F + 0.2 { p.squash(-0.16 * Motion.ring(t - F - 0.2, 17, 8)) }
        switch kind {
        case .windmill:
            let whirl = Double(3 + min(5, Int(mood.load * 4)))   // 越忙转得越快
            p.wheel = -side * CGFloat(whirl * 2 * .pi * (1 - exp(-1.7 * max(0, t - c))) / (1 - exp(-1.7 * (Motion.entry - c))))
        case .beat:
            for k in 0..<3 {
                let b = t - A - 0.1 - Double(k) * 0.62
                p.size += 0.17 * max(0, Motion.ring(b, 22, 9)) + 0.11 * max(0, Motion.ring(b - 0.2, 22, 9))
            }
        case .float:
            let k = e(t, A, A + 0.7) * (1 - e(t, F, Motion.entry - 0.15))
            p.y += 52 * k; p.lean += side * 2 * .pi * e(t, A + 0.1, F + 0.3); p.turn += 0.5 * k * CGFloat(sin((t - A) * 2.2))
        case .spout:
            p.lean += side * 0.2 * (e(t, A, A + 0.25) - e(t, F - 0.3, F + 0.2)); p.squash(-0.1 * (e(t, A + 0.15, A + 0.3) - e(t, F - 0.3, F)))
        case .swallow:
            for k in 0..<3 { p.squash(0.2 * Motion.ring(t - A - 0.75 - 0.3*Double(k), 22, 10)) }
        default: break
        }
        return p
    }

    /// 零件的动作，i 从左到右
    func part(_ i: Int, _ n: Int, at o: CGPoint, _ t: Double) -> PartPose {
        var p = PartPose()
        let e = Motion.ease, A = Motion.act, F = Motion.fold
        switch kind {
        case .burst:        // 炸开成一圈，绕着跑一圈，再吸回来
            let k = 0.95 * e(t, A, A + 0.22) * (1 - e(t, F - 0.25, F + 0.1)) - 0.12 * Motion.ring(t - F - 0.08, 18, 8) + 0.1 * Motion.ring(t - A - 0.2, 14, 5)
            let a = side * 2 * .pi * e(t, A + 0.05, F + 0.05)
            let r = CGPoint(x: o.x * (1 + k), y: o.y * (1 + k))
            p.x = r.x * cos(a) - r.y * sin(a) - o.x; p.y = r.x * sin(a) + r.y * cos(a) - o.y
            p.spin = a; p.z = 16 * k * CGFloat(sin(t * 7 + Double(i) * 1.7))
        case .grow:         // 先缩到底，再像行情一样逐根长高、起伏、归位
            let d = Double(i) * 0.09, down = e(t, A - 0.1, A + 0.06) - e(t, A + 0.1 + d, A + 0.4 + d)
            let live = e(t, A + 0.5 + d, A + 0.8 + d) * (1 - e(t, F, F + 0.35))
            p.sy = 1 - 0.88 * down + 0.22 * Motion.ring(t - A - 0.36 - d, 16, 7) + 0.3 * live * CGFloat(sin(t * 6.5 + Double(i) * 2.1))
        case .steps:        // 从左到右接力跳两轮
            for round in 0..<2 {
                let u = (t - A - Double(round) * 0.95 - Double(i) * 0.11) / 0.36
                if u > 0, u < 1 { p.y += CGFloat(4*u*(1-u)) * 24; p.spin = 0 }
                let q = 0.22 * Motion.ring((u - 1) * 0.36, 22, 10); p.sy *= 1 - q; p.sx *= 1 + q
            }
        default: break
        }
        return p
    }

    /// 站定后的循环。首尾姿态一致。
    func idle(_ t: Double) -> Pose {
        var p = Pose()
        let P = Motion.loop, e = Motion.ease
        if mood.alerts > 0 {        // 有事找你：每轮跳几下催你，跳的次数就是条数（最多 5）
            let hops = min(mood.alerts, 5)
            p.squash(0.02 * CGFloat(sin(2 * .pi * t / (P/3))))
            for k in 0..<hops {
                let u = (t - 0.5 - Double(k) * 0.42) / 0.3, a = t - 0.8 - Double(k) * 0.42
                if u > 0, u < 1 { p.y += CGFloat(4*u*(1-u)) * 20; p.squash(-0.08) }
                let fade = 1 - e(t, 5.6, P)
                p.squash(0.18 * Motion.ring(a, 22, 10) * fade); p.card += -4 * Motion.ring(a, 24, 10) * fade
            }
            p.y += p.card
            p.turn = side * 0.5 * (e(t, 3.4, 3.8) - e(t, 5.0, 5.4))
            return p
        }
        if mood.asleep {            // 没运行：歪着打盹，头一点一点，中途惊醒一下
            let nap = e(t, 0.1, 1.3) - e(t, 5.7, 5.85)
            p.lean = side * (0.3 * nap + 0.05 * nap * CGFloat(sin(2 * .pi * t / 2.1)))
            p.squash(0.11 * nap + 0.045 * nap * CGFloat(sin(2 * .pi * t / 2.1 + 1)))
            p.turn = -side * 0.35 * nap
            p.squash(-0.1 * Motion.ring(t - 5.72, 16, 7) * (1 - e(t, 6.1, P)))
            return p
        }
        p.squash(0.02 * CGFloat(sin(2 * .pi * t / (P/3))))
        let look = 0.62 * (e(t, 0.5, 0.85) - e(t, 1.75, 2.0)) - 0.5 * (e(t, 2.1, 2.5) - e(t, 3.5, 3.9))
        p.turn = side * look
        p.lean = -side * look * 0.09
        switch kind {
        case .windmill:
            p.wheel = -side * 2 * .pi * CGFloat(1 + min(6, Int(mood.load * 5))) * (mood.load > 0.2 ? CGFloat(t / P) : e(t, 4.0, 6.2))
        case .spout, .float:
            p.lean += 0.11 * CGFloat(sin(2 * .pi * t / (P/2)))
            p.y = (kind == .float ? 9 : 4) * CGFloat(1 - cos(2 * .pi * t / (P/2)))
        case .beat:
            for k in 0..<5 { let b = t - 0.2 - Double(k) * 1.2; p.size += 0.09 * max(0, Motion.ring(b, 22, 9)) + 0.06 * max(0, Motion.ring(b - 0.2, 22, 9)) }
        default:
            p.squash(0.13 * (e(t, 4.5, 4.7) - e(t, 4.7, 4.78)))
            let u = (t - 4.76) / 0.34
            if u > 0, u < 1 { p.y = CGFloat(4*u*(1-u)) * 17; p.squash(-0.09 * CGFloat(abs(1 - 2*u))); p.lean += side * 0.13 * CGFloat(sin(u * .pi)) }
            let a = t - 5.1
            if a > 0 { let fade = 1 - e(t, 6.0, P); p.squash(0.2 * Motion.ring(a, 20, 8) * fade); p.card = -4 * Motion.ring(a, 21, 8) * fade; p.y = p.card }
        }
        return p
    }

    /// 回家：微微上提，拉长身体扎进凹槽
    func exit(_ t: Double, from s: CGPoint, size: CGFloat) -> Pose {
        var p = Pose()
        let u = CGFloat(t / Motion.leave), fall = max(0, (u - 0.28) / 0.72), k = fall * fall
        let lift = 13 * sin(min(1, u / 0.56) * .pi)
        p.x = s.x + (home.x - s.x) * k
        p.y = s.y + (home.y - s.y) * k + lift * (1 - k)
        p.size = size + (homeSize - size) * k
        p.squash(u < 0.28 ? 0.1 * sin(u / 0.28 * .pi) : -0.2 * sin(fall * .pi))
        p.turn = -side * 2 * .pi * Motion.ease(Double(u), 0.1, 1)
        return p
    }
}

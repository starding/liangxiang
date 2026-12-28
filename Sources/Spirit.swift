import Foundation
import simd

/// 弹簧：被推一下会过头、晃两下再停住
struct Spring {
    var x = SIMD2<Float>.zero, v = SIMD2<Float>.zero
    mutating func step(_ dt: Float, to goal: SIMD2<Float>, k: Float, c: Float) { v += ((goal - x) * k - v * c) * dt; x += v * dt }
    func still(at goal: SIMD2<Float> = .zero) -> Bool { simd_length(v) < 0.02 && simd_length(x - goal) < 0.003 }
}

/// 图形这一刻的姿势，由鼠标推动：浮起来、朝鼠标侧过去，划得越快动得越大，鼠标停住它也停住。
/// 坐标以图标中心为原点、图标宽度为 1，y 向上。
final class Spirit {
    typealias V = SIMD2<Float>
    let puppet: Puppet, mood: Mood
    private(set) var lift = Spring(), tilt = Spring(), swing = Spring(), gaze = Spring(), angle = Spring(), parts: [Spring]
    private(set) var power: Float, phase: Float = 0, lid: Float = 0, hop: Float = 0
    private var squat = Spring()
    var crouch: Float { squat.x.x }
    /// 快跳出来了，先往下蹲；站到外面；完整表演给的劲
    var bracing = false, standing = false, vigor: Float = 0
    private let side: Float, loose: Float   // loose：多容易被拨转。整块图标转多了会露出底下原来那个
    private var time: Float = 0, last: V?, calm: Float = 0, blinkAt: Float = 0.08, order: [Float]
    static let deep: Float = 0.16           // 蹲到底时压扁多少
    private static let grip: Float = 64     // 转动时每一格的吸力

    /// from：指针刚碰到图标时的位置
    init(_ p: Puppet, from: V, mood: Mood = Mood()) {
        puppet = p; self.mood = mood; side = from.x < 0 ? 1 : -1
        parts = .init(repeating: Spring(), count: p.comps.count)
        // 离鼠标近的先动，像被碰到后传开
        order = p.comps.map { abs($0.at.x - from.x) }
        power = mood.asleep ? 0.7 : 1
        tilt.v = V(from.x, from.y) * 6
        loose = p.whole || p.move == .grow || p.move == .relay ? 0.25 : p.round ? 2.4 : 1
        swing.v.x = -side * 1.7 * loose
        // 刚好够越过一格；格子密的多转几格
        angle.v.x = -side * (p.move == .roll ? 21.5 : max(2.7 * Spirit.grip.squareRoot() / Float(p.turns), 7))
    }

    /// 落回图标里：还浮着，砸下去压扁，再弹起来
    func land() {
        standing = false; vigor = 0; lift.x.x = 0.5; lift.v.x = -9; tilt = Spring(); swing = Spring(); time = 1; blinkAt = time
        squat.x.x = 0.25; squat.v.x = 22
    }
    func blink() { blinkAt = time }

    private var ramp: Float { min(1, time / 0.12) }      // 起步从零长大，免得第一帧就歪
    private var busy: Float { min(Float(mood.load), 1.5) }

    /// pointer 为 nil 表示鼠标已经离开：很快收平，不拖尾巴
    func step(_ dt: Float, pointer: V?) {
        guard dt > 0 else { return }
        let n = Int((dt * 240).rounded(.up)), was = last
        for i in 1...n { advance(dt / Float(n), pointer.map { p in was.map { $0 + (p - $0) * Float(i) / Float(n) } ?? p }) }
    }

    private func advance(_ real: Float, _ pointer: V?) {
        let away = pointer == nil, dt = real * (away ? 1 : mood.asleep ? 0.55 : 1 + 0.35 * busy)      // 没打开的慢半拍，忙的快一些
        time += dt
        var v = V.zero
        if let p = pointer { if let l = last { v = (p - l) / dt }; last = p }
        let raw = simd_length(v), speed = min(raw, 10)
        if raw > 10 { v *= 10 / raw }
        calm = speed > 0.05 ? 0 : calm + dt
        let look = pointer.map { simd_clamp($0, V(-0.6, -0.6), V(0.6, 0.6)) } ?? .zero

        lift.step(dt, to: V(goal(away), 0), k: away ? 420 : 230, c: away ? 38 : 21)
        tilt.v += v * (5 * dt)
        tilt.step(dt, to: look * (standing ? 0.30 : 0.52), k: away ? 420 : 190, c: away ? 38 : 17)
        // 从侧面划过会把它拨转一点；圆的更容易转
        if let p = pointer { swing.v.x += (p.x * v.y - p.y * v.x - v.x * 0.25) * 6 * loose * dt }
        if busy > 0.5, !away { swing.v.x += sin(time * 26) * busy * 18 * dt }
        swing.step(dt, to: .zero, k: puppet.round ? 60 : 130, c: puppet.round ? 7 : 9)

        // 扇和甩：有劲才动，劲来自鼠标，停下就慢慢收
        if time > 0.42 { power *= exp(-dt * 4.5) }
        power = max(min(1.1, power + speed * dt * 1.6), vigor)
        if busy > 0.5, !away { power = max(power, 0.75) }
        phase += dt * (12 + 7 * min(power, 1)) * (standing ? 0.8 : 1)
        squat.step(dt, to: V(bracing ? 1 : 0, 0), k: bracing ? 260 : 560, c: bracing ? 28 : 21)
        hop = 0
        for k in 0..<min(mood.alerts, 3) where !standing { let u = (time - 0.3 - Float(k) * 0.34) / 0.26; if u > 0, u < 1 { hop = 4*u*(1-u) } }

        // 转：鼠标沿切线拨它，最后总停在一格上，和原图标对得上
        let turns = Float(puppet.turns)
        if let p = pointer { let r = p - puppet.pivot; angle.v.x += (r.x * v.y - r.y * v.x - v.x * 0.35) * dt * 40 }
        angle.v.x += (-Spirit.grip * sin(turns * angle.x.x) / turns - (abs(angle.v.x) < 6 ? 6.5 : 3) * angle.v.x) * dt
        angle.x.x += angle.v.x * dt

        // 看：眼睛转向鼠标，离开后回正；忙的时候左右乱瞟
        let eyes = busy > 0.5 && !away ? V(0.4 * sin(time * 11), look.y) : look
        gaze.step(dt, to: puppet.glance(simd_clamp(eyes, V(-0.5, -0.5), V(0.5, 0.5)) * 0.13), k: 260, c: 24)
        lid = max(blink(blinkAt), blink(blinkAt + 0.32))
        if speed > 6, time > blinkAt + 1.2 { blinkAt = time }      // 猛地划过会吓得眨眼

        // 各个零件：先依次动一遍，之后鼠标靠近谁谁就起来
        for i in parts.indices {
            let t = time - order[i] * 0.4; var goal: Float = t > 0 && t < 0.2 && !standing ? 1 : 0
            if let p = pointer, !standing { let d = puppet.move == .burst ? p - puppet.comps[i].at : V(p.x - puppet.comps[i].at.x, 0); goal = max(goal, min(1, power * 1.4) * 0.9 * exp(-(d*d).sum() / 0.03) * (time > 0.3 ? 1 : 0)) }
            parts[i].step(dt, to: V(goal, 0), k: 330, c: 17)
        }

        if away {
            let k = exp(-dt * 20), notch = (angle.x.x * turns / (2 * .pi)).rounded() * 2 * .pi / turns
            swing.x *= k; swing.v *= k; gaze.x *= k; power *= k; lid *= k; blinkAt = -9
            angle.x.x = notch + (angle.x.x - notch) * k; angle.v *= k
            for i in parts.indices { parts[i].x *= k; parts[i].v *= k }
        }
    }

    private func goal(_ away: Bool) -> Float { away || standing ? 0 : bracing ? 0.3 : mood.asleep ? 0.65 : 1 }
    /// 合眼快，睁眼慢
    private func blink(_ at: Float) -> Float {
        let u = time - at, e = { (x: Float) -> Float in x * x * (3 - 2 * x) }
        return u <= 0 || u >= 0.25 ? 0 : u < 0.07 ? e(u / 0.07) : u < 0.10 ? 1 : 1 - e((u - 0.10) / 0.15)
    }
    /// 一次扇动，0 平 1 折到底：压下去快，抬起来慢
    func beat(_ lag: Float = 0) -> Float { let p = phase - lag; return reach * (0.5 - 0.5 * cos(p + 0.5 * (1 - cos(p)))) }
    /// 摆动：多大，此刻在哪边
    var reach: Float { power * ramp }
    func sweep(_ lag: Float) -> Float { reach * sin(phase - lag) }

    /// 不会再动了：可以停止刷新
    func settled(away: Bool) -> Bool {
        guard calm > 0.1, time > 0.45 + 0.34 * Float(min(mood.alerts, 3)), !bracing, squat.still(), vigor == 0, away || busy <= 0.5,
              lift.still(at: V(goal(away), 0)), simd_length(tilt.v) < 0.02, swing.still(), power < 0.02 else { return false }
        switch puppet.move {
        case .blink: return simd_length(gaze.v) < 0.02 && lid == 0 && time > blinkAt + 0.6
        case .spin, .roll: return abs(angle.v.x) < 0.02 && abs(sin(Float(puppet.turns) * angle.x.x / 2)) < 0.02
        case .burst, .grow, .relay: return parts.allSatisfy { $0.still() }
        default: return true
        }
    }

    /// 在图标里的位置：浮起、侧身、下蹲、跳
    var perch: float4x4 {
        let c = puppet.pivot, k = 1 + 0.075 * lift.x.x, q = Spirit.deep * crouch
        return .move(c.x, c.y - 0.12 * q + 0.10 * hop, 0.055 * lift.x.x + 0.04 * hop) * .scale(k / (1 - q).squareRoot(), k * (1 - q)) * facing * .move(-c.x, -c.y)
    }
    /// 侧身和歪头
    var facing: float4x4 { .turn(tilt.x.x, 0, 1, 0) * .turn(-tilt.x.y, 1, 0, 0) * .turn(swing.x.x, 0, 0, 1) }
}

extension float4x4 {
    static func move(_ x: Float, _ y: Float, _ z: Float = 0) -> float4x4 { var m = matrix_identity_float4x4; m.columns.3 = SIMD4(x, y, z, 1); return m }
    static func scale(_ x: Float, _ y: Float) -> float4x4 { float4x4(diagonal: SIMD4(x, y, 1, 1)) }
    static func turn(_ a: Float, _ x: Float, _ y: Float, _ z: Float) -> float4x4 { float4x4(simd_quatf(angle: a, axis: SIMD3(x, y, z))) }
    /// 以 c 为支点
    func about(_ c: SIMD2<Float>) -> float4x4 { .move(c.x, c.y) * self * .move(-c.x, -c.y) }
}

extension Puppet {
    /// 各个零件此刻的样子。g 是整个图形的位置
    func limbs(_ s: Spirit, in g: float4x4) -> [Limb] {
        func limb(_ k: Int, _ m: float4x4 = matrix_identity_float4x4) -> Limb {
            var l = Limb(); let w = g * m, r = w.transpose; l.slice = Float(k); l.inv = w.inverse
            l.step = min(1, (0..<3).map { let c = r[$0]; return simd_length(SIMD3(c.x, c.y, c.z)) }.min()!)
            return l
        }
        switch move {
        case .tilt: return [limb(0)]
        case .spin, .roll: return [limb(0, float4x4.turn(s.angle.x.x, 0, 0, 1).about(pivot))]
        case .flutter:      // 沿中线对折，像翅膀一样扇
            var l = limb(0); l.bend.x = pivot.x; l.fold = 0.85 * s.beat(); return [l]
        case .wag:          // 尾巴摆过去，身子往反方向带一点
            var l = limb(0, float4x4.turn(-0.14 * s.sweep(0.5), 0, 1, 0).about(pivot))
            l.bend = SIMD4(lowHalf: tail.from, highHalf: tail.axis); l.wave = SIMD4(0.085 * s.reach, s.phase, tail.len, 1.3); l.step *= 0.8
            return [l]
        case .flap:         // 翅膀绕着接缝折过来，身体被带着往上抬
            let up = float4x4.move(0, 0.04 * s.beat(0.6)) * float4x4.turn(0.05 * s.sweep(0.6), 0, 0, 1).about(pivot)
            return [limb(0, up)] + wings.enumerated().map { limb($0 + 1, up * float4x4.turn(1.05 * s.beat(), $1.out.y, -$1.out.x, 0).about($1.hinge)) }
        case .blink:
            return [limb(0)] + eyes.enumerated().map { i, e in
                var l = limb(i + 1, .move(s.gaze.x.x, s.gaze.x.y) * float4x4.scale(1 + 0.14 * s.lid, 1 - 0.78 * s.lid).about(e.at)); l.pad = 0.008; return l
            }
        case .burst:        // 往外散开，自己也转一点
            return comps.enumerated().map { i, b in let x = s.parts[i].x.x, d = simd_normalize(b.at - pivot + 1e-4) * 0.06 * x
                return limb(i, .move(d.x, d.y, 0.05 * x) * float4x4.turn(0.22 * x, 0, 0, 1).about(b.at)) }
        case .relay:        // 一个接一个跳，落地压扁一下
            return comps.enumerated().map { i, b in let x = s.parts[i].x.x, dip = min(x, 0), foot = V(b.at.x, Puppet.unit(b.hi).y)
                return limb(i, .move(0, 0.11 * max(x, 0), 0.05 * max(x, 0)) * float4x4.scale(1 - 0.6 * dip, 1 + dip).about(foot)) }
        case .grow:         // 从脚下长高
            return comps.enumerated().map { i, b in
                var l = limb(i); let h = b.size.y / Float(Puppet.m), x = max(s.parts[i].x.x, -1)
                let foot = Puppet.unit(b.hi).y, more = min(0.34 * x * h, max(0, 0.36 - foot - h)); l.grow = SIMD4(foot, h, more, min(b.size.x / Float(Puppet.m) / 2, h / 4)); if more < 0 { l.step *= 1 + more / h }
                return l
            }
        }
    }
}

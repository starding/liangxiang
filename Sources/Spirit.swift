import CoreGraphics
import Foundation
import simd

/// 弹簧：被推一下会过头、晃两下再停住。
struct Spring<T: SIMD> where T.Scalar == Float {
    var x = T.zero, v = T.zero
    mutating func step(_ dt: Float, to goal: T, k: Float, c: Float) { v += ((goal - x) * k - v * c) * dt; x += v * dt }
    var still: Bool { (0..<T.scalarCount).allSatisfy { abs(v[$0]) < 0.02 } }
}

/// 图标这一刻的姿势，由鼠标推动：从哪边进来就往哪边晃，划得越快动得越大，鼠标停住它也停住。
/// 坐标以图标中心为原点、图标宽度为 1，y 向下。
final class Spirit {
    typealias V = SIMD2<Float>
    let puppet: Puppet
    private(set) var sway = Spring<V>(), gaze = Spring<V>(), angle = Spring<V>(), puff = Spring<V>(), lift: [Spring<V>]
    private(set) var power: Float = 1, phase: Float = 0, lid: Float = 0
    let side: Float
    private var time: Float = 0, last: V?, calm: Float = 0, blinkAt: Float = 0.05, order: [Float]
    private static let grip: Float = 64     // 转动时每一格的吸力

    /// from：指针刚碰到图标时的位置
    init(_ p: Puppet, from: V) {
        puppet = p; side = abs(from.x) < 0.06 ? (Bool.random() ? 1 : -1) : (from.x < 0 ? 1 : -1)
        lift = .init(repeating: Spring(), count: p.comps.count)
        // 离鼠标近的先动，像被碰到后传开
        order = p.comps.map { Float($0.c.x) / Float(Puppet.m) - 0.5 }.map { abs($0 - from.x) }
        sway.v = V(side * 1.5, from.y > 0.25 ? -0.9 : -0.3)
        puff.v = V(9, 0)
        // 刚好够越过一格；格子密的多转几格
        angle.v.x = side * (p.move == .roll ? 21.5 : max(2.7 * Spirit.grip.squareRoot() / Float(p.turns), 7))
    }

    /// 起步从零长大，免得第一帧就歪
    var ramp: Float { min(1, time / 0.14) }

    /// pointer 为 nil 表示鼠标已经离开：很快收平，不拖尾巴
    func step(_ dt: Float, pointer: V?) {
        time += dt
        var v = V.zero
        if let p = pointer { if let l = last { v = (p - l) / dt }; last = p }
        let raw = (v*v).sum().squareRoot(), speed = min(raw, 10)
        if raw > 10 { v *= 10 / raw }
        calm = speed > 0.05 ? 0 : calm + dt

        sway.v += v * (6 * dt)
        sway.step(dt, to: .zero, k: 230, c: 10)
        let far = (sway.x*sway.x).sum().squareRoot(); if far > 0.14 { sway.x *= 0.14 / far }

        // 扇和甩：有劲才动，劲来自鼠标，停下就慢慢收
        if time > 0.38 { power *= exp(-dt * 5) }
        power = min(1.15, power + speed * dt * 1.6)
        phase += dt * (13 + 8 * min(power, 1))

        // 转：鼠标沿切线拨它，最后总停在一格上，和原图标对得上
        let n = Float(puppet.turns), o = puppet.pivot / Float(Puppet.m) - 0.5
        if let p = pointer { let r = p - o; angle.v.x += (r.x * v.y - r.y * v.x + v.x * 0.35) * dt * 40 }
        angle.v.x += (-Spirit.grip * sin(n * angle.x.x) / n - (abs(angle.v.x) < 6 ? 6.5 : 3) * angle.v.x) * dt
        angle.x.x += angle.v.x * dt

        // 看：眼睛转向鼠标，离开后回正
        let look = pointer.map { simd_clamp($0, V(-0.5, -0.5), V(0.5, 0.5)) } ?? .zero
        gaze.step(dt, to: look * (puppet.move == .bulge ? 0.1 : 0.13), k: 260, c: 24)
        lid = max(blink(blinkAt, 0.2), blink(blinkAt + 0.27, 0.15))
        if speed > 6, time > blinkAt + 1.2 { blinkAt = time }      // 猛地划过会吓得眨眼

        puff.step(dt, to: V(min(speed * 0.35, 1), 0), k: 240, c: 11)

        // 各个零件：先依次动一遍，之后鼠标靠近谁谁就起来
        for i in lift.indices {
            let c = puppet.comps[i].c / Float(Puppet.m) - 0.5, t = time - order[i] * 0.4
            var goal: Float = t > 0 && t < 0.2 ? 1 : 0
            if let p = pointer { let d = puppet.move == .burst ? p - c : V(p.x - c.x, 0); goal = max(goal, min(1, power * 1.4) * 0.9 * exp(-(d*d).sum() / 0.03) * (time > 0.3 ? 1 : 0)) }
            lift[i].step(dt, to: V(goal, 0), k: 330, c: 17)
        }

        if pointer == nil {
            let k = exp(-dt * 20), notch = (angle.x.x * n / (2 * .pi)).rounded() * 2 * .pi / n
            sway.x *= k; sway.v *= k; gaze.x *= k; puff.x *= k; puff.v *= k; power *= k; lid *= k; blinkAt = -9
            angle.x.x = notch + (angle.x.x - notch) * k; angle.v *= k
            for i in lift.indices { lift[i].x *= k; lift[i].v *= k }
        }
    }

    private func blink(_ at: Float, _ d: Float) -> Float { time > at && time < at + d ? sin(.pi * (time - at) / d) : 0 }

    /// 不会再动了：可以停止刷新
    var settled: Bool {
        guard calm > 0.1, time > 0.4 else { return false }
        switch puppet.move {
        case .blink: return gaze.still && lid == 0 && time > blinkAt + 0.45
        case .spin, .roll: return sway.still && angle.still && abs(sin(Float(puppet.turns) * angle.x.x / 2)) < 0.02
        case .burst, .grow, .relay: return sway.still && power < 0.02 && lift.allSatisfy { $0.still && abs($0.x.x) < 0.02 }
        case .bulge: return sway.still && puff.still
        default: return sway.still && power < 0.02
        }
    }
    /// 停稳后和原图标一样，可以把自己藏起来
    var neutral: Bool { puppet.move != .blink || (gaze.x*gaze.x).sum() < 0.0001 }
    func image() -> CGImage { puppet.image(self) }
}

import AppKit
import simd

/// 一次演出用到的全部材料，可以在后台准备
struct Cast {
    let art: Art, kind: Kind, names: [String], tokens: [Relief], snore: Relief?
    /// 画成玻璃的。道具由系统画成水滴，不用备方砖
    let glass: Bool

    init(_ art: Art, kind: Kind?, props: [String], asleep: Bool, dark: Bool, glass: Bool, _ p: Painter) {
        self.art = art; self.glass = glass
        var k = kind ?? art.puppet.move.kind
        if art.puppet.comps.count < 2, [.burst, .grow, .steps].contains(k) { k = .plain }      // 拆不开就蹦跳
        self.kind = k
        names = props; tokens = glass ? [] : props.map { Props.token($0, art.accent, dark: dark, p) }
        snore = asleep ? Props.letter("Z", p) : nil
    }
}

/// 一颗水滴此刻在哪、多大、里面的符号显出来多少。单位 pt
struct Drop { var at: SIMD2<Float>, size: Float, seen: Float }

/// 出场图形身边的小东西：道具、红珠子、水花、热气、灰尘、呼噜、分身。
/// 都是「时间 → 这一刻画什么」，时间从起跳算起。
struct Props {
    let cast: Cast, motion: Motion
    let peak: SIMD2<Float>, home: SIMD2<Float>      // 站位和图标的中心，单位 pt
    let floor: Float, span: ClosedRange<Float>      // 卡片上沿的高度和左右边界
    let size: Float                                 // 图形站出来的边长
    let px: (SIMD2<Float>) -> SIMD2<Float>          // pt → 画布像素
    let scale: Float

    /// 最后一样东西什么时候演完
    var end: Double { motion.mood.asleep ? Motion.entry + Motion.loop : motion.mood.alerts > 0 ? Motion.entry + 3 : Motion.entry }

    // MARK: 材料

    private static let n = 128
    private static func ink(_ draw: (CGRect) -> Void) -> [Float] {
        var px = [UInt8](repeating: 0, count: n*n*4)
        px.withUnsafeMutableBytes { b in       // 系统符号画不进只有透明度的位图
            let c = CGContext(data: b.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n*4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
            draw(CGRect(x: 0, y: 0, width: n, height: n)); NSGraphicsContext.restoreGraphicsState()
        }
        return (0..<n*n).map { Float(px[$0*4+3]) / 255 }
    }
    private static func rgb(_ c: NSColor) -> SIMD3<Float> { let s = c.usingColorSpace(.sRGB) ?? .gray; return SIMD3(Float(s.redComponent), Float(s.greenComponent), Float(s.blueComponent)) }
    private static func write(_ s: String, _ size: CGFloat, _ w: NSFont.Weight, in r: CGRect) {
        let f = NSFont.monospacedSystemFont(ofSize: size, weight: w), a = NSAttributedString(string: s, attributes: [.font: f, .foregroundColor: NSColor.black]), b = a.boundingRect(with: .zero, options: [.usesDeviceMetrics])
        a.draw(with: CGRect(x: r.midX - b.midX, y: r.midY - b.midY, width: b.width, height: b.height), options: [.usesDeviceMetrics])
    }

    /// 道具：一块像键帽的小方砖，上面印着系统符号，或直接写的文字
    static func token(_ name: String, _ tint: NSColor, dark: Bool, _ p: Painter) -> Relief {
        let tile = ink { r in NSColor.black.setFill(); NSBezierPath(roundedRect: r.insetBy(dx: 10, dy: 10), xRadius: 33, yRadius: 33).fill() }
        let sign = ink { r in
            guard let s = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 50, weight: .semibold)) else { write(name, name.count > 2 ? 34 : 46, .bold, in: r); return }
            let k = min(1, 66 / max(s.size.width, s.size.height)), w = s.size.width * k, h = s.size.height * k
            s.draw(in: CGRect(x: r.midX - w/2, y: r.midY - h/2, width: w, height: h))
        }
        let body = rgb(dark ? NSColor(white: 0.22, alpha: 1) : .white), print = rgb(tint == .systemGray ? (dark ? .white : NSColor(white: 0.15, alpha: 1)) : tint)
        return Relief(p, [Relief.Piece(colour: sign.map { simd_mix(body, print, .init(repeating: $0)) }, alpha: tile)], base: .init(repeating: .zero, count: n*n), shell: Relief.distance(tile), whole: true)
    }
    /// 白字带一圈深色，放在什么桌面上都看得清
    static func letter(_ s: String, _ p: Painter) -> Relief {
        let a = ink { write(s, 84, .heavy, in: $0) }
        return Relief(p, [Relief.Piece(colour: .init(repeating: .one, count: n*n), alpha: a)], base: .init(repeating: SIMD4(0.2, 0.22, 0.27, 0), count: n*n), shell: Relief.distance(a), whole: false, rim: 0.05)
    }

    // MARK: 演

    private func statue(_ r: Relief, at p: SIMD2<Float>, size: Float, _ m: float4x4, thick: Float, round: Float, alpha: Float = 1) -> Stroke {
        var s = Scene(); let c = px(p); s.place = SIMD4(c.x, c.y, size * scale, 0.72); s.thick = thick; s.round = round; s.rim = r.rim; s.alpha = alpha; s.body = Show.body(cast, 1)
        var l = Limb(); l.inv = m.inverse; return .statue(s, [l], r)
    }
    private func dot(_ k: Speck.Kind, _ p: SIMD2<Float>, _ r: Float, long: Float = 1, _ c: SIMD3<Float>, alpha: Float, turn: Float = 0) -> Speck {
        Speck(k, px(p), SIMD2(r * long, r) * scale, c, alpha: alpha, turn: turn)
    }

    /// 画在图形后面的
    func behind(_ t: Double) -> [Stroke] { clones(t) + chips(t) + [.specks(beads(t) + water(t) + dust(t) + steam(t))] + sleep(t) }

    /// 头顶那一圈，第 i 件排在哪
    private func spot(_ i: Int) -> SIMD2<Float> {
        let n = cast.names.count, a = n == 1 ? Float.pi/2 : Float.pi * (0.84 - 0.68 * Float(i) / Float(n - 1)); return SIMD2(88 * cos(a), 12 + 72 * sin(a))
    }
    /// 抛出来：冲过头一点再收住
    private func toss(_ s: Double) -> Float { Float(1 - exp(-7.5*s) * (cos(9.5*s) + 0.4 * sin(9.5*s))) }
    /// 被吞下去多少，1 是已经不见了
    private func gulp(_ i: Int, _ s: Double) -> Float { Float(min(1, max(0, (s - 0.77 - Double(i) * 0.21) / 0.38))) }

    /// 方砖从身体里抛出来排在头顶，再收回去；吞的时候一件件掉进去
    private func chips(_ t: Double) -> [Stroke] {
        cast.tokens.enumerated().compactMap { i, r in
            let s = t - Motion.act - Double(i) * 0.09, e = Motion.ease; guard s > 0 else { return nil }
            let spot = spot(i), out = toss(s)
            if motion.kind == .swallow {
                let k = gulp(i, s); if k >= 1 { return nil }
                let p = spot * (1 - k*k) * out + SIMD2(0, 24 * sin(k * .pi))
                return statue(r, at: peak + p, size: 40 * min(1, out) * (1 - 0.65*k*k), .turn(2.4 * k, 0, 0, 1) * .turn(-2.4 * (1 - out), 0, 1, 0), thick: 0.075, round: 0.05)
            }
            let stay = Motion.fold - Motion.act - 0.03 * Double(i), b = Float((s - stay) / 0.30); if b >= 1 { return nil }
            // 收回时先往外让一下再加速
            let back = b <= 0 ? 0 : b * b * (2.4 * b - 1.4), p = spot * out * (1 - back)
            let sway = 0.16 * Float(sin(s * 2.4 + Double(i) * 2)) * e(s, 0.3, 0.7)
            return statue(r, at: peak + p, size: 40 * min(1.06, out) * (1 - 0.8 * max(0, back)), .turn(sway * 0.4, 0, 0, 1) * .turn(sway - 2.6 * (1 - out) + 2.2 * max(0, back), 0, 1, 0), thick: 0.075, round: 0.05)
        }
    }

    /// 水滴从卡片里分出来，升到头顶，再沉回去；吞的时候一颗颗掉进去
    func drops(_ t: Double) -> [Drop] {
        let e = Motion.ease, none = Drop(at: .zero, size: 0, seen: 0)
        return cast.names.indices.map { i in
            let s = t - Motion.act + 0.06 - Double(i) * 0.09; guard s > 0 else { return none }
            let spot = spot(i), from = SIMD2(spot.x * 0.62, floor - 20 - peak.y), out = toss(s), swell = 38 * min(1.05, 0.6 + 0.4 * out), seen = e(s, 0.08, 0.24)
            if motion.kind == .swallow {
                let k = gulp(i, s); if k >= 1 { return none }
                return Drop(at: peak + (from + (spot - from) * out) * (1 - k*k) + SIMD2(0, 24 * sin(k * .pi)), size: swell * (1 - 0.65*k*k), seen: seen)
            }
            let stay = Motion.fold - Motion.act - 0.03 * Double(i), b = Float((s - stay) / 0.34); if b >= 1 { return none }
            let back = b <= 0 ? 0 : b * b * (2.2 * b - 1.2), sway = SIMD2(Float(sin(s * 2.1 + Double(i) * 2)) * 2, Float(sin(s * 2.7 + Double(i))) * 2.5) * e(s, 0.3, 0.8)
            return Drop(at: peak + from + (spot + sway - from) * out * (1 - back), size: swell * (1 - 0.4 * max(0, back)), seen: seen * (1 - e(s - stay, 0.1, 0.24)))
        }
    }

    /// 有几条待处理就掉几颗珠子，在卡片上弹几下，贴着脚边往两侧排，排不下的摞上去
    private func beads(_ t: Double) -> [Speck] {
        let n = min(motion.mood.alerts, 8), by = cast.art.relief.half * size + 9, wide: Float = 13, red = SIMD3<Float>(1, 0.23, 0.19)
        return (0..<n).flatMap { i -> [Speck] in
            let s = Float(t - Motion.act - 0.1 - Double(i) * 0.12); guard s > 0 else { return [] }
            let dir = i % 2 == 0 ? motion.side : -motion.side, room = dir > 0 ? span.upperBound - peak.x : peak.x - span.lowerBound
            let row = max(1, Int((room - 8 - by) / wide) + 1), layer = i / 2 / row, x = by + wide * (Float(i / 2 % row) + 0.5 * Float(layer)), base = floor + 5.5 + 10 * Float(layer)
            let g: Float = 1500, h = peak.y + 30 - base, fall = (2*h/g).squareRoot(), out = min(1, s / 0.5)
            var y = h - g*s*s/2, rest = s - fall, v = (2*g*h).squareRoot() * 0.42
            if rest >= 0 { y = 0; for _ in 0..<4 { let T = 2*v/g; if rest < T { y = v*rest - g*rest*rest/2; break }; rest -= T; v *= 0.42 } }
            let p = SIMD2(peak.x + dir * x * out * (2 - out), base + max(0, y)), near = layer > 0 ? 0 : max(0, 1 - max(0, y) / 40)
            return [dot(.shade, SIMD2(p.x + 1.5, floor), 2.6, long: 2.6, .zero, alpha: 0.42 * near), dot(.ball, p, 5.8 * min(1, s * 8), red, alpha: 1)]
        }
    }

    private func water(_ t: Double) -> [Speck] {
        guard motion.kind == .spout else { return [] }
        let top = peak + SIMD2(motion.side * -5, size * 0.28), life: Float = 0.85, blue = SIMD3<Float>(0.42, 0.74, 1)
        return (0..<30).compactMap { i in
            let s = Float(t - Motion.act - 0.25 - Double(i) * 0.048); guard s > 0, s < life else { return nil }
            let r = Float((i * 37) % 10) / 10 - 0.45, v = SIMD2(r * 105, 250 - 40 * abs(r)), p = top + v * s + SIMD2(0, -340 * s*s), now = v + SIMD2(0, -680 * s)
            return dot(.water, p, (2.1 + 0.85 * Float(i % 4)) * (1 - 0.35 * s / life), long: 1 + min(0.7, simd_length(now) / 480), blue, alpha: min(1, s * 14) * min(1, (life - s) * 6), turn: atan2(now.y, now.x))
        }
    }

    /// 很久没打开：起跳时抖落一层灰
    private func dust(_ t: Double) -> [Speck] {
        guard motion.mood.dusty, t < 1.3 else { return [] }
        return (0..<16).map { i in
            let a = Float(i) / 15 * .pi, far = 0.55 + Float((i * 7) % 5) * 0.16, k = Float(1 - exp(-4*t)), e = Motion.ease
            return dot(.puff, home + SIMD2(cos(a) * 60 * k * far, sin(a) * 46 * k * far + 5), (4 + Float((i * 5) % 4) * 2.4) * (0.5 + k), SIMD3(repeating: 0.72), alpha: 0.7 * (1 - e(t, 0.15, 1.25)))
        }
    }

    /// CPU 高：头顶冒热气，越高冒得越密
    private func steam(_ t: Double) -> [Speck] {
        guard motion.mood.load > 0.5 else { return [] }
        let n = 5 + Int(min(motion.mood.load, 2) * 4), life = 1.6, top = peak + SIMD2(0, size * 0.28)
        return (0..<n).compactMap { i in
            let s = t - Motion.act - Double(i) * life / Double(n); guard s > 0 else { return nil }
            let u = s.truncatingRemainder(dividingBy: life), k = Float(u / life), d: Float = i % 2 == 0 ? 1 : -1
            return dot(.puff, top + SIMD2(d * (20 + 8 * Float(sin(u * 4)) + 8 * k), 52 * k), 6 + 12 * k, SIMD3(repeating: 0.93), alpha: 0.75 * sin(k * .pi))
        }
    }

    private func sleep(_ t: Double) -> [Stroke] {
        guard let z = cast.snore else { return [] }
        let life = 2.4, top = peak + SIMD2(0, size * 0.26)
        return (0..<2).compactMap { i in
            let s = t - Motion.entry - 0.9 - Double(i) * life / 2; guard s > 0, t < end else { return nil }
            let k = Float(s.truncatingRemainder(dividingBy: life) / life), last = Motion.entry + Motion.loop - life
            if t - Double(k) * life > last { return nil }       // 快演完时不再冒新的
            return statue(z, at: top + SIMD2(motion.side * (-16 - 30 * k + 6 * sin(k * 7)), 52 * k), size: 22 + 16 * k, .turn(0.25 * sin(k * 6), 0, 0, 1) * .turn(0.5 * sin(k * 5), 0, 1, 0), thick: 0.07, round: 0.04, alpha: min(1, sin(k * .pi) * 1.8))
        }
    }

    /// 分身：一左一右跳出来各自忙，再合回本体
    private func clones(_ t: Double) -> [Stroke] {
        guard motion.kind == .clones else { return [] }
        let d = Motion.fold - Motion.act + 0.35, art = cast.art, calm = Spirit(art.puppet, from: .zero), foot = art.relief.foot
        return (0..<4).compactMap { i in
            let s = t - Motion.act - Double(i) * 0.08, k = Motion.ease(s, 0, 0.36) - Motion.ease(s, d - 0.35, d); guard s > 0, k > 0.01 else { return nil }
            let dir: Float = i % 2 == 0 ? 1 : -1, far = Float(i / 2), w = size * (1 - k * (0.44 + 0.14 * far)), hop = abs(Float(sin(s * 5.5 + Double(i) * 0.9))) * 13 * k
            var sc = Scene(); let c = px(peak + SIMD2(dir * (62 + 38 * far) * k, (size - w) * foot + hop))
            sc.place = SIMD4(c.x, c.y, w * scale, 0.7); sc.rim = art.relief.rim; sc.body = Show.body(cast, 1)
            return .statue(sc, art.puppet.limbs(calm, in: .turn(dir * 0.35 * k * Float(sin(s * 5.5 + Double(i))), 0, 1, 0) * .move(-art.relief.mid, 0)), art.relief)
        }
    }
}

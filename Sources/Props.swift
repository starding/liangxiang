import AppKit

/// 出场图形身边的小东西：道具卡、红珠子、水花、热气、灰尘、呼噜。
final class Props {
    let layer = CALayer()
    private let dark: Bool, scale: CGFloat
    private let t0 = CACurrentMediaTime()

    init(dark: Bool, scale: CGFloat) { self.dark = dark; self.scale = scale }

    struct State { var p: CGPoint; var size: CGFloat = 1; var alpha: CGFloat = 1; var spin: CGFloat = 0 }

    func add(_ l: CALayer, from start: Double, for d: Double, loop: Bool = false, _ f: (Double) -> State) {
        let n = max(2, Int(d * 60)), s = (0...n).map { f(d * Double($0) / Double(n)) }
        l.opacity = loop ? 0 : Float(s.last!.alpha)
        l.position = s.last!.p
        for (path, v) in [("position", s.map { NSValue(point: $0.p) } as [Any]), ("opacity", s.map { $0.alpha }),
                          ("transform.scale", s.map { $0.size }), ("transform.rotation.z", s.map { $0.spin })] {
            let a = CAKeyframeAnimation(keyPath: path); a.values = v; a.duration = d; a.beginTime = t0 + start
            a.fillMode = loop ? .backwards : .both; a.isRemovedOnCompletion = false
            if loop { a.repeatCount = .infinity }
            l.add(a, forKey: path)
        }
        layer.addSublayer(l)
    }

    private func image(_ size: CGSize, _ draw: @escaping (CGRect) -> Void) -> CALayer {
        let l = CALayer(); l.bounds = CGRect(origin: .zero, size: size); l.contentsScale = scale
        l.contents = NSImage(size: size, flipped: false) { draw($0); return true }.layerContents(forContentsScale: scale)
        return l
    }
    private func dot(_ r: CGFloat, _ c: NSColor) -> CALayer {
        let l = CALayer(); l.bounds = CGRect(x: 0, y: 0, width: r*2, height: r*2); l.cornerRadius = r; l.backgroundColor = c.cgColor
        return l
    }

    /// 道具：系统符号名，或直接写文字
    private func chip(_ name: String, _ tint: NSColor) -> CALayer {
        let color = tint == .systemGray ? (dark ? NSColor.white : .black) : tint
        let l = image(CGSize(width: 36, height: 36)) { r in
            let conf = NSImage.SymbolConfiguration(pointSize: 16, weight: .semibold).applying(.init(paletteColors: [color]))
            if let s = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(conf) {
                s.draw(in: CGRect(x: r.midX - s.size.width/2, y: r.midY - s.size.height/2, width: s.size.width, height: s.size.height))
            } else {
                let a = NSAttributedString(string: name, attributes: [.font: NSFont.monospacedSystemFont(ofSize: 13, weight: .bold), .foregroundColor: color])
                a.draw(at: CGPoint(x: r.midX - a.size().width/2, y: r.midY - a.size().height/2))
            }
        }
        l.backgroundColor = (dark ? NSColor(white: 0.2, alpha: 1) : .white).cgColor
        l.cornerRadius = 11; l.cornerCurve = .continuous
        l.shadowOpacity = 0.3; l.shadowRadius = 6; l.shadowOffset = CGSize(width: 0, height: -2)
        return l
    }

    /// 从身体里抛出来排在头顶，再收回去；swallow 时反过来，一件件掉进去
    func chips(_ names: [String], tint: NSColor, center: CGPoint, swallow: Bool) {
        let n = names.count
        for (i, name) in names.enumerated() {
            let ang = n == 1 ? Double.pi/2 : Double.pi * (0.84 - 0.68 * Double(i) / Double(n - 1))
            let spot = CGPoint(x: center.x + 88 * cos(ang), y: center.y + 12 + 72 * sin(ang))
            let mix = { (k: CGFloat) in CGPoint(x: center.x + (spot.x - center.x)*k, y: center.y + (spot.y - center.y)*k) }
            let start = Motion.act + Double(i) * 0.09
            if swallow {
                add(chip(name, tint), from: start, for: 1.15 + Double(i) * 0.21) { t in
                    let end = 1.15 + Double(i) * 0.21, k = CGFloat(max(0, (t - end + 0.36) / 0.36)), pop = Motion.ease(t, 0, 0.2)
                    var p = mix(1 - k * k); p.y += 26 * sin(k * .pi)
                    return State(p: p, size: pop * (1 - 0.7*k*k), alpha: k >= 1 ? 0 : 1, spin: 2.6 * k)
                }
            } else {
                let stay = Motion.fold - Motion.act + 0.06 * Double(i) - 0.09 * Double(i)
                add(chip(name, tint), from: start, for: stay + 0.28) { t in
                    let out = CGFloat(1 - exp(-9*t) * cos(11*t)), back = Motion.ease(t, stay, stay + 0.28)
                    var p = mix(out * (1 - back)); p.y += 3 * CGFloat(sin(t * 4 + Double(i)))
                    return State(p: p, size: min(1.1, out) * (1 - 0.75 * back), alpha: back >= 1 ? 0 : min(1, CGFloat(t * 14)), spin: 0.12 * CGFloat(sin(t * 3 + Double(i) * 2)) + (1 - min(1, out)) * -1.5)
                }
            }
        }
    }

    /// 有几条待处理就掉几颗珠子，落在卡片上弹几下
    func beads(_ count: Int, from c: CGPoint, floor: CGFloat, range: ClosedRange<CGFloat>) {
        let n = min(count, 8), right = range.upperBound - c.x > c.x - range.lowerBound
        for i in 0..<n {
            let b = dot(6, .systemRed)
            let x = right ? min(range.upperBound - 8, c.x + 50 + CGFloat(i) * 15) : max(range.lowerBound + 8, c.x - 50 - CGFloat(i) * 15)
            let h0 = c.y - floor
            add(b, from: Motion.act + 0.1 + Double(i) * 0.12, for: 1.1) { t in
                let g: CGFloat = 1500, T1 = Double((2*(h0 + 30)/g).squareRoot())
                var y = h0 + 30 - g*CGFloat(t*t)/2, rest = t - T1, v = (2*g*(h0+30)).squareRoot() * 0.45
                if rest >= 0 {
                    y = 0
                    for _ in 0..<4 { let T = Double(2*v/g); if rest < T { y = v*CGFloat(rest) - g*CGFloat(rest*rest)/2; break }; rest -= T; v *= 0.45 }
                }
                let k = CGFloat(min(1, t / 0.45))
                return State(p: CGPoint(x: c.x + (x - c.x)*k, y: floor + 6 + max(0, y)), size: min(1, CGFloat(t * 9)), alpha: 1)
            }
        }
    }

    func spout(from c: CGPoint) {
        for i in 0..<26 {
            let r = CGFloat((i * 37) % 10) / 10 - 0.45, d = 0.85
            let l = dot(2.5 + CGFloat(i % 4), NSColor(srgbRed: 0.35, green: 0.68, blue: 1, alpha: 1))
            add(l, from: Motion.act + 0.25 + Double(i) * 0.055, for: d) { t in
                State(p: CGPoint(x: c.x + r * 110 * CGFloat(t), y: c.y + 250 * CGFloat(t) - 330 * CGFloat(t*t)), size: 1 - 0.4 * CGFloat(t/d), alpha: t >= d ? 0 : min(1, CGFloat((d - t) * 5)))
            }
        }
    }

    /// 很久没打开：起跳时抖落一层灰
    func dust(from c: CGPoint) {
        for i in 0..<14 {
            let a = Double(i) / 13 * .pi, far = 0.55 + CGFloat((i * 7) % 5) * 0.16, l = dot(2 + CGFloat((i * 5) % 4) * 1.6, NSColor(white: 0.72, alpha: 0.75)), d = 1.2
            add(l, from: Motion.crouch, for: d) { t in
                let k = CGFloat(1 - exp(-4*t))
                return State(p: CGPoint(x: c.x + CGFloat(cos(a)) * 66 * k * far, y: c.y + CGFloat(sin(a)) * 52 * k * far + 5), size: 0.5 + k, alpha: 1 - Motion.ease(t, 0.2, d))
            }
        }
    }

    /// CPU 高：头顶冒热气，越高冒得越密
    func steam(from c: CGPoint, load: Double) {
        let n = 3 + Int(min(load, 2) * 3), d = 1.5
        for i in 0..<n {
            let s: CGFloat = i % 2 == 0 ? 1 : -1
            add(dot(6, NSColor(white: dark ? 0.95 : 0.6, alpha: 0.8)), from: Motion.act + Double(i) * d / Double(n), for: d, loop: true) { t in
                let k = CGFloat(t / d)
                return State(p: CGPoint(x: c.x + s * (24 + 9 * CGFloat(sin(t * 5))), y: c.y + 52 * k), size: 0.5 + 1.1 * k, alpha: 0.8 * sin(k * .pi))
            }
        }
    }

    func snore(from c: CGPoint, side: CGFloat) {
        let d = 2.1
        for i in 0..<2 {
            let z = image(CGSize(width: 26, height: 28)) { r in
                let f = NSFont.systemFont(ofSize: 20, weight: .heavy)
                NSAttributedString(string: "Z", attributes: [.font: f, .foregroundColor: NSColor.white, .strokeColor: NSColor(white: 0.15, alpha: 1), .strokeWidth: -7]).draw(at: CGPoint(x: 5, y: 2))
            }
            add(z, from: Motion.entry + 0.9 + Double(i) * d / 2, for: d, loop: true) { t in
                let k = CGFloat(t / d)
                return State(p: CGPoint(x: c.x + side * (-16 - 30 * k + 6 * sin(k * 7)), y: c.y + 56 * k), size: 0.7 + 0.8 * k, alpha: min(1, sin(k * .pi) * 1.6), spin: 0.25 * sin(k * 6))
            }
        }
    }

    /// 分身：一左一右跳出来各自忙，再合回本体
    func clones(_ im: CGImage, size: CGFloat, center: CGPoint, foot: CGFloat) {
        for i in 0..<4 {
            let l = CALayer(); l.bounds = CGRect(x: 0, y: 0, width: size, height: size); l.contents = im; l.minificationFilter = .trilinear
            l.anchorPoint = CGPoint(x: 0.5, y: foot)
            let dir: CGFloat = i % 2 == 0 ? 1 : -1, far = CGFloat(i / 2), base = CGPoint(x: center.x, y: center.y + size * (foot - 0.5))
            let d = Motion.fold - Motion.act + 0.35
            add(l, from: Motion.act + Double(i) * 0.08, for: d) { t in
                let k = Motion.ease(t, 0, 0.32) - Motion.ease(t, d - 0.35, d)
                let hop = CGFloat(abs(sin(t * 6 + Double(i) * 0.9))) * 15 * k
                return State(p: CGPoint(x: base.x + dir * (62 + 40 * far) * k, y: base.y + hop), size: 1 - k * (0.42 + 0.14 * far), alpha: k <= 0.01 ? 0 : 1, spin: dir * 0.12 * k * CGFloat(sin(t * 6 + Double(i))))
            }
        }
    }
}

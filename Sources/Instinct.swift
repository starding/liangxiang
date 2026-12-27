import AppKit
import simd

/// 看形状决定怎么动。不认识任何具体应用，只认几何特征；动多少由鼠标决定（见 Spirit）。
/// 齐底的柱子会长、成对的小点会眨、转得回来的会转、拼色的接缝会扇、左右对称的会振翅、剩下的甩尾巴。
enum Instinct: String {
    case grow, blink, spin, roll, burst, flap, relay, flutter, wag, bulge
}

/// 在 128 像素的小图上分析形状，再按当时的姿势画出一帧；Dock 图标在屏幕上只有 80 像素左右。
struct Puppet {
    typealias RGB = SIMD3<Float>
    typealias V = SIMD2<Float>
    static let m = 128, K = Sculptor.n / m, M = m * m

    struct Blob { var px: [Int]; var c = V.zero, lo = V(1e6, 1e6), hi = V(-1e6, -1e6), color = RGB.zero
        var size: V { hi - lo + 1 }
        init(_ p: [Int], _ col: [RGB]) {
            px = p
            for i in p { let v = V(Float(i % m), Float(i / m)); c += v; lo = simd_min(lo, v); hi = simd_max(hi, v); color += col[i] }
            c /= Float(p.count); color /= Float(p.count)
        }
    }

    var col: [RGB], ink: [Float], base: [RGB], tile: [Float]   // 颜色、图形不透明度、空底板、图标外形
    let whole: Bool
    var move = Instinct.wag
    private var blobs: [Blob] = []
    private(set) var comps: [Blob] = []
    private(set) var pivot = V(Float(m)/2, Float(m)/2), turns = 1, eyes: [Blob] = [], wings: [(Blob, V, V)] = []
    private var top: Float = 0, foot = Float(m), ground: [RGB] = [], body: [Float] = [], rest: [Float] = [], still: [RGB] = [], parts: [[Float]] = []
    private var tail = (from: V.zero, axis: V(1, 0), len: Float(1), wavy: false)

    /// 输入 512 像素的数据；ink 为 nil 表示图形和底板分不开
    init(px: [UInt8], ink big: [Float]?, plate: [RGB]?) {
        let n = Sculptor.n, K = Puppet.K, M = Puppet.M
        col = .init(repeating: .zero, count: M); ink = .init(repeating: 0, count: M); base = col; tile = ink; whole = big == nil
        for y in 0..<Puppet.m { for x in 0..<Puppet.m {
            var c = RGB.zero, a: Float = 0, g: Float = 0, gc = RGB.zero, b = RGB.zero
            for yy in 0..<K { for xx in 0..<K {
                let i = (y*K+yy)*n + x*K+xx, p = RGB(Float(px[i*4]), Float(px[i*4+1]), Float(px[i*4+2])) / 255
                c += p; a += Float(px[i*4+3]) / 255
                if let big, let plate { g += big[i]; gc += p * big[i]; b += plate[i] }
            } }
            let i = y*Puppet.m + x, q = Float(K*K)
            tile[i] = a / q
            let own = a > 0 ? c / a : .zero
            if whole { col[i] = own; base[i] = own; ink[i] = tile[i] }
            else { ink[i] = g / q; col[i] = g > 0.01 ? gc / g : own; base[i] = g > 0.01 ? b / q : own }
        } }
        read()
        if !whole { liftShadow() }
        prepare()
    }

    // MARK: 看

    private static func near(_ i: Int) -> [Int] { let x = i % m, y = i / m; return [x > 0 ? i-1 : -1, x < m-1 ? i+1 : -1, y > 0 ? i-m : -1, y < m-1 ? i+m : -1].filter { $0 >= 0 } }

    private func flood(_ ok: [Bool], byColor: Bool) -> [Blob] {
        var seen = [Bool](repeating: false, count: Puppet.M), out = [Blob]()
        for s in 0..<Puppet.M where ok[s] && !seen[s] {
            var q = [s], h = 0, sum = col[s]; seen[s] = true
            while h < q.count {
                let i = q[h]; h += 1
                for j in Puppet.near(i) where ok[j] && !seen[j] {
                    if byColor, Sculptor.dist(col[i], col[j]) > 0.07 || Sculptor.dist(col[j], sum / Float(q.count)) > 0.3 { continue }
                    seen[j] = true; q.append(j); sum += col[j]
                }
            }
            out.append(Blob(q, col))
        }
        return out
    }

    /// 剪影绕中心转 1/k 圈、或左右翻转后，和原来不重合的比例
    private func mismatch(_ f: (V) -> V) -> Float {
        var bad: Float = 0, all: Float = 0
        for i in 0..<Puppet.M {
            let q = f(V(Float(i % Puppet.m), Float(i / Puppet.m))), x = Int(q.x.rounded()), y = Int(q.y.rounded())
            let a = ink[i] > 0.5, b = x >= 0 && y >= 0 && x < Puppet.m && y < Puppet.m && ink[y*Puppet.m + x] > 0.5
            if a || b { all += 1; if a != b { bad += 1 } }
        }
        return all > 0 ? bad / all : 1
    }

    private mutating func read() {
        let m = Float(Puppet.m), mask = ink.map { $0 > 0.6 }, area = mask.reduce(0) { $0 + ($1 ? 1 : 0) }
        guard area > 60 else { move = .bulge; return }
        blobs = flood(mask, byColor: true).filter { $0.px.count > max(10, area / 400) }.sorted { $0.px.count > $1.px.count }
        if !whole { comps = flood(mask, byColor: false).filter { $0.px.count > max(10, area / 200) }.sorted { $0.c.x < $1.c.x } }

        // 齐底的一排柱子
        let feet = comps.map { $0.hi.y }.sorted()
        if comps.count >= 4, comps.filter({ abs($0.hi.y - feet[feet.count/2]) < m * 0.03 && $0.size.x < m * 0.25 }).count >= 4 { move = .grow; return }

        // 一对大小、高度、颜色都接近的小块
        let dots = blobs.filter { $0.px.count < max(area / (whole ? 25 : 12), 12) && $0.size.y > $0.size.x * 0.6 && $0.size.y < m * 0.3 }
        func tilted(_ a: Blob, _ b: Blob) -> Bool {   // 两条同样斜着的长条
            let u = Puppet.axis(a.px, a.c), v = Puppet.axis(b.px, b.c)
            return u.ratio > 2.5 && v.ratio > 2.5 && abs((u.dir * v.dir).sum()) > 0.94
        }
        for (i, a) in dots.enumerated() { for b in dots[(i+1)...] {
            let gap = abs(a.c.x - b.c.x), r = Float(a.px.count) / Float(b.px.count)
            if r < 2.4, r > 0.42, abs(a.c.y - b.c.y) < m * (tilted(a, b) ? 0.3 : 0.09), gap > m * 0.07, gap < m * 0.5, dots.count <= 5, comps.count < 6,
               Sculptor.dist(a.color, b.color) < 0.25, max(a.size.y, b.size.y) / min(a.size.y, b.size.y) < 1.6 { eyes = [a, b]; move = .blink; return }
        } }
        if whole { move = .bulge; return }

        let all = Blob((0..<Puppet.M).filter { mask[$0] }, col)
        func turned(_ k: Int, _ o: V) -> Float { let a = 2 * Float.pi / Float(k), c = cos(a), s = sin(a); return mismatch { let d = $0 - o; return o + V(d.x*c - d.y*s, d.x*s + d.y*c) } }
        // 外缘是圆的，整圈滚
        let mid = (all.lo + all.hi) / 2
        var rim = [Float](repeating: 0, count: 36)
        for i in all.px { let d = V(Float(i % Puppet.m), Float(i / Puppet.m)) - mid, k = Int((atan2(d.y, d.x) / (2 * .pi) + 0.5) * 35.99); rim[k] = max(rim[k], (d*d).sum().squareRoot()) }
        if rim.min()! > rim.max()! * 0.93 { move = .roll; pivot = mid; return }
        // 转得回来的
        for o in [V(m/2 - 0.5, m/2 - 0.5), all.c] { for k in stride(from: 12, through: 3, by: -1) where turned(k, o) < 0.2 && turned(k, o) < 0.6 * turned(2 * k, o) {   // 只转半格就对不上，才是真的对称
            pivot = o; turns = k
            if comps.count >= 4 { move = .burst; return }
            // 颜色也要对得上，否则转完会跳色
            var off: Float = 0; let a = 2 * Float.pi / Float(k)
            for i in all.px { let d = V(Float(i % Puppet.m), Float(i / Puppet.m)) - o, q = o + V(d.x*cos(a) - d.y*sin(a), d.x*sin(a) + d.y*cos(a))
                off += Sculptor.dist(col[i], col[min(max(Int(q.y), 0), Puppet.m-1)*Puppet.m + min(max(Int(q.x), 0), Puppet.m-1)]) }
            if off / Float(area) < 0.16 { move = .spin; return }
        } }
        // 拼色：小块沿着和主体的接缝扇
        if comps.count <= 2, blobs.count >= 2, blobs.count <= 7 {
            var own = [Int](repeating: -1, count: Puppet.M)
            for (k, b) in blobs.enumerated() { for i in b.px { own[i] = k } }
            // 相邻色块之间颜色是慢慢变的，说明整个图形是渐变，不是拼色
            var blend = 0, hard = 0
            for i in 0..<Puppet.M where own[i] >= 0 { for j in [i + 1, i + Puppet.m] where j < Puppet.M && own[j] >= 0 && own[j] != own[i] {
                if Sculptor.dist(col[i], col[j]) < 0.16 { blend += 1 } else { hard += 1 } } }
            for w in blobs[1...] where blend <= hard + 4 && w.px.count > area / 14 {
                let seam = w.px.filter { i in let x = i % Puppet.m, y = i / Puppet.m
                    for yy in max(0, y-3)...min(Puppet.m-1, y+3) { for xx in max(0, x-3)...min(Puppet.m-1, x+3) where own[yy*Puppet.m+xx] == 0 { return true } }
                    return false }
                guard seam.count > 8 else { continue }
                var jump: Float = 0     // 渐变色的“接缝”两侧几乎同色，不算
                for i in seam { let x = i % Puppet.m, y = i / Puppet.m; var best: Float = 9
                    for yy in max(0, y-3)...min(Puppet.m-1, y+3) { for xx in max(0, x-3)...min(Puppet.m-1, x+3) where own[yy*Puppet.m+xx] == 0 { best = min(best, Sculptor.dist(col[i], col[yy*Puppet.m+xx])) } }
                    jump += best }
                guard jump / Float(seam.count) > 0.24 else { continue }
                let s = Blob(seam, col), u = Puppet.axis(seam, s.c).dir
                var nrm = V(-u.y, u.x); if ((w.c - s.c) * nrm).sum() < 0 { nrm = -nrm }
                wings.append((w, s.c, nrm))
            }
            if !wings.isEmpty { move = .flap; return }
        }
        let nested = comps.indices.contains { i in comps.indices.contains { j in
            guard i < j else { return false }
            let o = simd_max(simd_min(comps[i].hi, comps[j].hi) - simd_max(comps[i].lo, comps[j].lo), V.zero), a = comps[i].size, b = comps[j].size
            return o.x * o.y > 0.4 * min(a.x * a.y, b.x * b.y)
        } }
        if comps.count >= 3, !nested { move = .relay; return }
        // 饱满的一团没有翅膀可扇
        if Float(area) / (all.size.x * all.size.y) < 0.72, mismatch({ V(2 * mid.x - $0.x, $0.y) }) < 0.17 { move = .flutter; pivot = mid; return }
        // 甩尾：离重心更远的那一头是尾巴
        let ax = Puppet.axis(all.px, all.c)
        let pr = all.px.map { ((V(Float($0 % Puppet.m), Float($0 / Puppet.m)) - all.c) * ax.dir).sum() }
        let lo = pr.min()!, hi = pr.max()!, d = hi > -lo ? ax.dir : -ax.dir
        tail = (all.c - d * min(hi, -lo), d, hi - lo, ax.ratio > 5)
        move = .wag
    }

    private static func axis(_ px: [Int], _ c: V) -> (dir: V, ratio: Float) {
        var xx: Float = 0, yy: Float = 0, xy: Float = 0
        for i in px { let d = V(Float(i % m), Float(i / m)) - c; xx += d.x*d.x; yy += d.y*d.y; xy += d.x*d.y }
        let a = 0.5 * atan2(2*xy, xx - yy), r = ((xx-yy)*(xx-yy) + 4*xy*xy).squareRoot()
        return (V(cos(a), sin(a)), (xx + yy + r) / max(xx + yy - r, 0.001))
    }

    // MARK: 动

    /// 一层图：哪些像素、从哪里取样
    private struct Layer { var ink: [Float]; var from: (V) -> V; var shade: Float = 1 }

    private func soft(_ b: Blob, grow r: Int = 1) -> [Float] {
        var o = [Float](repeating: 0, count: Puppet.M)
        for i in b.px { let x = i % Puppet.m, y = i / Puppet.m
            for yy in max(0, y-r)...min(Puppet.m-1, y+r) { for xx in max(0, x-r)...min(Puppet.m-1, x+r) { let j = yy*Puppet.m+xx; o[j] = ink[j] } } }
        return o
    }

    /// 图形投在底板上的淡影要跟着图形走，否则图形一动原地会留一圈
    private mutating func liftShadow() {
        let near = 11
        var gap = ink.map { $0 > 0.3 ? 0 : 99 }, q = gap.indices.filter { gap[$0] == 0 }, h = 0
        while h < q.count { let i = q[h]; h += 1; for j in Puppet.near(i) where gap[j] > gap[i] + 1 { gap[j] = gap[i] + 1; q.append(j) } }
        let zone = q.filter { gap[$0] <= near && tile[$0] > 0.98 }
        // 从外圈干净的底板往里填，再抹匀
        var clean = base, done = gap.map { $0 > near }
        for i in 0..<Puppet.M where tile[i] <= 0.98 { done[i] = false }
        for i in zone.reversed() { var c = RGB.zero, n: Float = 0; for j in Puppet.near(i) where done[j] { c += clean[j]; n += 1 }; if n > 0 { clean[i] = c / n; done[i] = true } }
        for _ in 0..<24 { for i in zone where done[i] { var c = RGB.zero, n: Float = 0; for j in Puppet.near(i) where done[j] { c += clean[j]; n += 1 }; if n > 0 { clean[i] = c / n } } }
        for i in zone where done[i] && ink[i] >= 0.02 { base[i] = clean[i] }     // 图形底下的底板原来是照着影子补的，偏灰
        for i in zone where done[i] {
            let l = clean[i].sum(), d = l - base[i].sum()
            guard l > 0.6, d > 0, d < 0.75, ink[i] < 0.02 else { continue }
            let s = min(d / l * 1.6, 0.6)
            guard s > 0.004 else { continue }
            col[i] = simd_clamp((base[i] - clean[i] * (1 - s)) / s, .zero, RGB(repeating: 1)); ink[i] = s; base[i] = clean[i]
        }
    }

    /// 分好哪些像素各自动、哪些不动，之后每一帧直接用
    private mutating func prepare() {
        ground = base
        let seen = (0..<Puppet.M).filter { ink[$0] > 0.5 }
        top = Float((seen.first ?? 0) / Puppet.m); foot = Float((seen.last ?? Puppet.M - 1) / Puppet.m)
        if move == .blink {     // 先把眼睛抹成周围的颜色
            for i in 0..<Puppet.M { ground[i] = base[i] * (1 - ink[i]) + col[i] * ink[i] }
            for e in eyes {
                let r = 5, x0 = max(0, Int(e.lo.x) - r), x1 = min(Puppet.m-1, Int(e.hi.x) + r), y0 = max(0, Int(e.lo.y) - r), y1 = min(Puppet.m-1, Int(e.hi.y) + r)
                var gap = [Int](repeating: 9, count: Puppet.M)
                for i in e.px { let x = i % Puppet.m, y = i / Puppet.m
                    for yy in max(0, y-r)...min(Puppet.m-1, y+r) { for xx in max(0, x-r)...min(Puppet.m-1, x+r) { let j = yy*Puppet.m+xx; gap[j] = min(gap[j], max(abs(xx-x), abs(yy-y))) } } }
                // 由外向内填，眼睛两侧深浅不同时不会露出一块补丁
                var hole = [Int](); for y in y0...y1 { for x in x0...x1 where gap[y*Puppet.m+x] <= 3 { hole.append(y*Puppet.m+x) } }
                var ring = RGB.zero, w: Float = 0
                for y in y0...y1 { for x in x0...x1 where gap[y*Puppet.m+x] == 4 { ring += ground[y*Puppet.m+x]; w += 1 } }
                for i in hole { ground[i] = ring / max(w, 1) }
                for _ in 0..<60 { for i in hole { var c = RGB.zero, n: Float = 0; for j in Puppet.near(i) { c += ground[j]; n += 1 }; ground[i] = c / n } }
            }
        }
        if !wings.isEmpty {
            body = ink; let mine = Set(blobs.flatMap { b in wings.contains { $0.0.px[0] == b.px[0] } ? [] : b.px })
            for (w, _, _) in wings { let halo = soft(w, grow: 3); for i in 0..<Puppet.M where halo[i] > 0 && !mine.contains(i) { body[i] = 0 } }
        }
        switch move {
        case .flap: parts = wings.map { soft($0.0, grow: 2) }
        case .grow, .burst, .relay:
            // 边缘像素归最近的零件，免得散开时带走邻居的碎屑
            var own = [Int](repeating: -1, count: Puppet.M), gap = own, q = [Int](), h = 0
            for (k, b) in comps.enumerated() { for i in b.px { own[i] = k; gap[i] = 0; q.append(i) } }
            while h < q.count { let i = q[h]; h += 1; if gap[i] < 5 { for j in Puppet.near(i) where own[j] < 0 && ink[j] > 0 { own[j] = own[i]; gap[j] = gap[i] + 1; q.append(j) } } }
            parts = comps.indices.map { k in (0..<Puppet.M).map { own[$0] == k ? ink[$0] : 0 } }
            rest = ink; for p in parts { for i in 0..<Puppet.M where p[i] > 0 { rest[i] = 0 } }
        case .blink: parts = eyes.map { soft($0) }
        default: break
        }
        still = paint(layers(Spirit(self, from: .zero)))
    }

    private func layers(_ s: Spirit) -> [Layer] {
        let m = Float(Puppet.m), sway = s.sway.x * m, high = max(foot - top, 1)
        // 图形像插在底板上的草：脚下几乎不动，越往上被带得越远
        let bend: (V) -> V = { [foot] q in q - sway * (0.2 + 0.8 * min(max((foot - q.y) / high, 0), 1)) }
        let beat = s.power * (0.5 - 0.5 * cos(s.phase))
        var ls = [Layer]()
        switch move {
        case .spin, .roll:
            let a = -s.angle.x.x, c = cos(a), n = sin(a), o = pivot, w = sway * 0.35
            ls = [Layer(ink: ink, from: { let d = $0 - w - o; return o + V(d.x*c - d.y*n, d.x*n + d.y*c) })]
        case .burst, .grow, .relay:
            ls = [Layer(ink: rest, from: { $0 })]
            for (i, (p, b)) in zip(parts, comps).enumerated() {
                let x = s.lift[i].x.x
                switch move {
                case .burst: let d = (b.c - pivot) * 0.24 * x + sway * 0.4; ls.append(Layer(ink: p, from: { $0 - d }))
                case .grow: let y = b.hi.y, k = 1 / max(0.4, 1 + 0.34 * x), w = sway; ls.append(Layer(ink: p, from: { let u = (y - $0.y) / high; return V($0.x - w.x * u, y + ($0.y - y) * k) }))
                default: let d = V(sway.x * 0.4, -m * 0.12 * x); ls.append(Layer(ink: p, from: { $0 - d }))
                }
            }
        case .blink:        // 眼睛跟着鼠标看
            let g = s.gaze.x * m
            for (p, e) in zip(parts, eyes) { let y = e.c.y, k = 1 / max(0.08, 2.6 / e.size.y, 1 - 0.95 * s.lid)   // 再小的眼睛闭上也留一条缝
 ls.append(Layer(ink: p, from: { let q = $0 - g; return V(q.x, y + (q.y - y) * k) })) }
        case .flap:         // 翅膀往下压时身体往上抬
            let up = V(0, m * 0.07 * beat)
            ls = [Layer(ink: body, from: { bend($0 + up) })]
            for (p, (_, h, n)) in zip(parts, wings) {
                let k = 1 / (1 - 0.68 * min(beat, 1.1))
                ls.append(Layer(ink: p, from: { let q = bend($0 + up), d = ((q - h) * n).sum(); return d > 0 ? q + n * (d * (k - 1)) : q }, shade: 1 - 0.14 * beat))
            }
        case .flutter:      // 以中线为轴，两边一起扇
            let k = 1 / (1 - 0.42 * beat), o = pivot, half = m * 0.35
            ls = [Layer(ink: ink, from: { let q = bend($0), d = (q.x - o.x) * k; return V(o.x + d, q.y + m * 0.13 * beat * (abs(d) / half - 0.45)) })]
        case .wag:
            let g = tail, n = V(-g.axis.y, g.axis.x), e = s.power * s.side * s.ramp, f = s.phase
            ls = [Layer(ink: ink, from: { let p = bend($0), u = min(max(((p - g.from) * g.axis).sum() / g.len, 0), 1.15)
                let a = g.wavy ? m * 0.07 * sin(f - 7 * u) : m * 0.14 * pow(u, 1.7) * sin(f - 1.3 * u)
                return p - n * (a * e) })]
        case .bulge:        // 整块图标：鼠标到哪里，哪里就像果冻一样鼓起来，边缘不动
            let o = V(m/2, m/2) + s.gaze.x * m * 5, a = 0.3 * s.puff.x.x, w = sway * 1.2, c = V(m/2, m/2)
            ls = [Layer(ink: ink, from: { let e = ($0 - c) / (m * 0.38), v = (e*e).sum(); guard v < 1 else { return $0 }
                let still = (1 - v) * (1 - v), d = ($0 - o) / (m * 0.4), r = (d*d).sum(), q = $0 - w * still
                return r < 1 ? q - ($0 - o) * (a * (1 - r) * (1 - r) * min(1, 3 * still)) : q })]
        }
        return ls
    }

    /// 按姿势画一帧。只画和静止时不一样的地方，其余透明，露出 Dock 自己的图标，底板才不会跟着跳
    func image(_ s: Spirit) -> CGImage {
        let W = Puppet.m, now = paint(layers(s))
        var hit = [Float](repeating: 0, count: Puppet.M), px = [UInt8](repeating: 0, count: Puppet.M*4)
        for i in 0..<Puppet.M where tile[i] > 0.02 { hit[i] = Sculptor.smooth(Sculptor.dist(now[i], still[i]), 0.003, 0.02) }
        // 往外扩两圈再羽化，盖住影子的边，也不露接缝
        for step in [1, W] {
            var wide = hit
            for i in 2*step..<Puppet.M - 2*step { wide[i] = max(hit[i], max(hit[i-step], hit[i+step]), max(hit[i-2*step], hit[i+2*step])) }
            for i in step..<Puppet.M - step { hit[i] = (wide[i-step] + 2 * wide[i] + wide[i+step]) / 4 }
        }
        for i in 0..<Puppet.M where hit[i] > 0.004 && tile[i] > 0.02 { Sculptor.write(&px, i, simd_min(now[i] + Puppet.glow, RGB(repeating: 1)), hit[i] * tile[i]) }
        return Puppet.cg(px)
    }
    /// 静止时的整张图，只用于检查
    func plain() -> CGImage {
        var px = [UInt8](repeating: 0, count: Puppet.M*4)
        for i in 0..<Puppet.M { Sculptor.write(&px, i, simd_min(still[i] + Puppet.glow, RGB(repeating: 1)), tile[i]) }
        return Puppet.cg(px)
    }
    /// Dock 画出来的图标比原图亮一点（实测约 5/255）
    private static let glow: Float = 0.021

    private func paint(_ ls: [Layer]) -> [RGB] {
        let W = Puppet.m; var out = ground
        for l in ls { for i in 0..<Puppet.M where tile[i] > 0.02 {
            let q = l.from(V(Float(i % W), Float(i / W)))
            guard q.x >= 0, q.y >= 0, q.x < Float(W-1), q.y < Float(W-1) else { continue }
            let x = Int(q.x), y = Int(q.y), tx = q.x - Float(x), ty = q.y - Float(y), j = y*W + x
            var a: Float = 0, c = RGB.zero
            for (k, w) in [(j, (1-tx)*(1-ty)), (j+1, tx*(1-ty)), (j+W, (1-tx)*ty), (j+W+1, tx*ty)] where l.ink[k] > 0 { a += l.ink[k]*w; c += col[k]*(l.ink[k]*w) }
            if a > 0 { out[i] = out[i]*(1-a) + c*l.shade }
        } }
        return out
    }
    private static func cg(_ px: [UInt8]) -> CGImage {
        let W = m
        return CGImage(width: W, height: W, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: W*4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: CGDataProvider(data: Data(px) as CFData)!,
                       decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
    }
}

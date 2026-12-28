import AppKit
import simd

/// 看形状决定怎么动。不认识任何具体应用，只认几何特征；动多少由鼠标决定（见 Spirit）。
/// 齐底的柱子会长、成对的小点会眨、转得回来的会转、拼色的接缝会扇、左右对称的会对折、有尾巴的会摆尾、剩下的只是侧身。
enum Instinct: String {
    case grow, blink, spin, roll, burst, flap, relay, flutter, wag, tilt
}

/// 在 128 像素的小图上分析形状，把图形拆成各自能动的零件。
/// 坐标以图标中心为原点、图标宽度为 1，y 向上。
struct Puppet {
    typealias RGB = SIMD3<Float>
    typealias V = SIMD2<Float>
    static let m = 128, M = m * m

    struct Blob { var px: [Int]; var c = V.zero, lo = V(1e6, 1e6), hi = V(-1e6, -1e6), color = RGB.zero
        var size: V { hi - lo + 1 }
        init(_ p: [Int], _ col: [RGB]) {
            px = p
            for i in p { let v = V(Float(i % m), Float(i / m)); c += v; lo = simd_min(lo, v); hi = simd_max(hi, v); color += col[i] }
            c /= Float(p.count); color /= Float(p.count)
        }
        var at: V { Puppet.unit(c) }
    }
    /// 小图上的像素位置换成以中心为原点的坐标
    static func unit(_ p: V) -> V { V((p.x + 0.5) / Float(m) - 0.5, 0.5 - (p.y + 0.5) / Float(m)) }

    let whole: Bool
    private(set) var move = Instinct.tilt, comps: [Blob] = [], eyes: [Blob] = []
    private(set) var pivot = V.zero, turns = 1, round = false
    private(set) var tail = (from: V.zero, axis: V(1, 0), len: Float(1))
    private(set) var wings: [(blob: Int, hinge: V, out: V)] = []
    private var room = [Float](repeating: 0, count: 16)     // 眼睛往一圈 16 个方向各能挪多远还留在脸上
    private var col: [RGB], ink: [Float], blobs: [Blob] = []

    init(_ cut: Cut) {
        let n = Sculptor.n, K = n / Puppet.m, q = Float(K*K)
        whole = cut.ink == nil; col = .init(repeating: .zero, count: Puppet.M); ink = .init(repeating: 0, count: Puppet.M)
        for y in 0..<Puppet.m { for x in 0..<Puppet.m {
            var c = RGB.zero, a: Float = 0, g: Float = 0, gc = RGB.zero
            for yy in 0..<K { for xx in 0..<K {
                let i = (y*K+yy)*n + x*K+xx, p = RGB(Float(cut.px[i*4]), Float(cut.px[i*4+1]), Float(cut.px[i*4+2])) / 255
                c += p; a += Float(cut.px[i*4+3]) / 255
                if let k = cut.ink { g += k[i]; gc += p * k[i] }
            } }
            let i = y*Puppet.m + x, own = a > 0 ? c / a : .zero
            col[i] = g > 0.01 ? gc / g : own; ink[i] = (whole ? a : g) / q
        } }
        read()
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

    /// 缩放到一样大叠在一起（或左右翻过来），有多像
    private func alike(_ a: Blob, _ b: Blob) -> Bool {
        let n = 12, sets = (Set(a.px), Set(b.px))
        func has(_ s: Set<Int>, _ b: Blob, _ x: Int, _ y: Int) -> Bool {
            let p = b.lo + (b.size - 1) * V(Float(x), Float(y)) / Float(n - 1); return s.contains(Int(p.y.rounded()) * Puppet.m + Int(p.x.rounded()))
        }
        func share(_ flip: Bool) -> Float {
            var both: Float = 0, any: Float = 0
            for y in 0..<n { for x in 0..<n { let p = has(sets.0, a, x, y), q = has(sets.1, b, flip ? n-1-x : x, y); if p || q { any += 1; if p && q { both += 1 } } } }
            return both / max(any, 1)
        }
        return max(share(false), share(true)) > 0.55
    }

    private mutating func read() {
        let m = Float(Puppet.m), mask = ink.map { $0 > 0.6 }, area = mask.reduce(0) { $0 + ($1 ? 1 : 0) }
        guard area > 60 else { return }
        blobs = flood(mask, byColor: true).filter { $0.px.count > max(10, area / 400) }.sorted { $0.px.count > $1.px.count }
        if !whole { comps = flood(mask, byColor: false).filter { $0.px.count > max(10, area / 200) }.sorted { $0.c.x < $1.c.x } }
        if comps.count > Painter.most { comps = [] }      // 太碎的不拆

        // 齐底的一排柱子
        let feet = comps.map { $0.hi.y }.sorted()
        if comps.count >= 4, comps.filter({ abs($0.hi.y - feet[feet.count/2]) < m * 0.03 && $0.size.x < m * 0.25 }).count >= 4 { move = .grow; return }

        // 一对大小、高度、颜色、形状都接近的小块
        let dots = blobs.filter { $0.px.count < max(area / (whole ? 25 : 12), 12) && $0.size.y > $0.size.x * 0.6 && $0.size.y < m * 0.3 }
        // 眼睛是饱满的一小团，长在一整片同色的脸上
        func plump(_ b: Blob) -> Bool {
            var xx: Float = 0, yy: Float = 0, xy: Float = 0; let k = Float(b.px.count)
            for i in b.px { let d = V(Float(i % Puppet.m), Float(i / Puppet.m)) - b.c; xx += d.x*d.x; yy += d.y*d.y; xy += d.x*d.y }
            return k > 2 * b.size.y && k / (4 * .pi * ((xx/k + 1/12) * (yy/k + 1/12) - xy*xy/k/k).squareRoot()) > 0.85      // 不是细线，也不是弯的
        }
        func around(_ b: Blob) -> (own: Set<Int>, ring: [Int], face: RGB) {     // 连同外面三圈的范围，第三圈，那里的颜色
            var ring = b.px, own = Set(b.px)
            for _ in 0..<3 { ring = ring.flatMap(Puppet.near).filter { own.insert($0).inserted } }
            return (own, ring, ring.reduce(RGB.zero) { $0 + col[$1] } / Float(max(ring.count, 1)))
        }
        func onFace(_ b: Blob) -> Bool { let a = around(b); return a.ring.filter { Sculptor.dist(col[$0], a.face) > 0.2 }.count * 8 < a.ring.count }
        func tilted(_ a: Blob, _ b: Blob) -> Bool {   // 两条同样斜着的长条
            let u = Puppet.axis(a.px, a.c), v = Puppet.axis(b.px, b.c)
            return u.ratio > 2.5 && v.ratio > 2.5 && abs((u.dir * v.dir).sum()) > 0.94
        }
        for (i, a) in dots.enumerated() { for b in dots[(i+1)...] {
            let gap = abs(a.c.x - b.c.x), r = Float(a.px.count) / Float(b.px.count)
            if r < 2.4, r > 0.42, abs(a.c.y - b.c.y) < m * (tilted(a, b) ? 0.3 : 0.09), gap > m * 0.07, gap < m * 0.5, dots.count <= 5, comps.count < 6,
               Sculptor.dist(a.color, b.color) < 0.25, max(a.size.y, b.size.y) / min(a.size.y, b.size.y) < 1.6, alike(a, b), [a, b].allSatisfy({ plump($0) && onFace($0) }) {
                eyes = [a, b]; move = .blink
                let spots = eyes.map(around), own = spots[0].own.union(spots[1].own)
                room = room.indices.map { k in
                    let t = Float(k) / 16 * 2 * .pi, d = V(cos(t), -sin(t))
                    let far = (1...13).first { s in zip(eyes, spots).contains { e, spot in e.px.contains { i in
                        let x = min(max(i % Puppet.m + Int((d.x * Float(s)).rounded()), 0), Puppet.m-1), y = min(max(i / Puppet.m + Int((d.y * Float(s)).rounded()), 0), Puppet.m-1), j = y*Puppet.m + x
                        return !own.contains(j) && Sculptor.dist(col[j], spot.face) > 0.2 } } } ?? 14
                    return Float(max(0, far - 5)) / m       // 离脸的边缘留一点空
                }
                return
            }
        } }
        if whole { return }

        let all = Blob((0..<Puppet.M).filter { mask[$0] }, col)
        func turned(_ k: Int, _ o: V) -> Float { let a = 2 * Float.pi / Float(k), c = cos(a), s = sin(a); return mismatch { let d = $0 - o; return o + V(d.x*c - d.y*s, d.x*s + d.y*c) } }
        // 外缘是圆的，整圈滚
        let mid = (all.lo + all.hi) / 2
        var rim = [Float](repeating: 0, count: 36)
        for i in all.px { let d = V(Float(i % Puppet.m), Float(i / Puppet.m)) - mid, k = Int((atan2(d.y, d.x) / (2 * .pi) + 0.5) * 35.99); rim[k] = max(rim[k], (d*d).sum().squareRoot()) }
        pivot = Puppet.unit(mid)
        if rim.min()! > rim.max()! * 0.955 { move = .roll; return }
        // 转得回来的
        for o in [V(m/2 - 0.5, m/2 - 0.5), all.c] { for k in stride(from: 12, through: 3, by: -1) where turned(k, o) < 0.2 && turned(k, o) < 0.6 * turned(2 * k, o) {   // 只转半格就对不上，才是真的对称
            pivot = Puppet.unit(o); turns = k
            if comps.count >= 4 { move = .burst; return }
            // 颜色也要对得上，否则转完会跳色
            var off: Float = 0; let a = 2 * Float.pi / Float(k)
            for i in all.px { let d = V(Float(i % Puppet.m), Float(i / Puppet.m)) - o, q = o + V(d.x*cos(a) - d.y*sin(a), d.x*sin(a) + d.y*cos(a))
                off += Sculptor.dist(col[i], col[min(max(Int(q.y), 0), Puppet.m-1)*Puppet.m + min(max(Int(q.x), 0), Puppet.m-1)]) }
            if off / Float(area) < 0.16 { move = .spin; return }
        } }
        turns = 1
        // 拼色：小块沿着和主体的接缝扇
        if comps.count <= 2, blobs.count >= 2, blobs.count <= 7 {
            let own = owners(blobs.map { $0.px }, within: 0)
            // 相邻色块之间颜色是慢慢变的，说明整个图形是渐变，不是拼色
            var blend = 0, hard = 0
            for i in 0..<Puppet.M where own[i] >= 0 { for j in [i + 1, i + Puppet.m] where j < Puppet.M && own[j] >= 0 && own[j] != own[i] {
                if Sculptor.dist(col[i], col[j]) < 0.16 { blend += 1 } else { hard += 1 } } }
            for (n, w) in blobs.enumerated().dropFirst() where blend <= hard + 4 && w.px.count > area / 14 {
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
                var out = V(-u.y, u.x); if ((w.c - s.c) * out).sum() < 0 { out = -out }
                wings.append((n, s.at, V(out.x, -out.y)))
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
        if Float(area) / (all.size.x * all.size.y) < 0.72, mismatch({ V(2 * mid.x - $0.x, $0.y) }) < 0.17 { move = .flutter; return }
        // 尾巴：一头粗一头细，细的那头伸出去
        let ax = Puppet.axis(all.px, all.c)
        let pr = all.px.map { ((V(Float($0 % Puppet.m), Float($0 / Puppet.m)) - all.c) * ax.dir).sum() }
        let lo = pr.min()!, hi = pr.max()!, d = hi > -lo ? ax.dir : -ax.dir, len = hi - lo, reach = max(hi, -lo)
        let thin = Float(pr.filter { (hi > -lo ? $0 : -$0) > reach - len * 0.3 }.count), thick = Float(pr.filter { (hi > -lo ? $0 : -$0) < reach - len * 0.7 }.count)
        round = rim.min()! > rim.max()! * 0.6
        if comps.count == 1, !round, ax.ratio > 1.35, thin < thick * 0.72 { move = .wag; let e = Puppet.unit(all.c - d * min(hi, -lo)); tail = (e, V(d.x, -d.y), len / m) }
    }

    private static func axis(_ px: [Int], _ c: V) -> (dir: V, ratio: Float) {
        var xx: Float = 0, yy: Float = 0, xy: Float = 0
        for i in px { let d = V(Float(i % m), Float(i / m)) - c; xx += d.x*d.x; yy += d.y*d.y; xy += d.x*d.y }
        let a = 0.5 * atan2(2*xy, xx - yy), r = ((xx-yy)*(xx-yy) + 4*xy*xy).squareRoot()
        return (V(cos(a), sin(a)), (xx + yy + r) / max(xx + yy - r, 0.001))
    }

    /// 每个像素归最近的一块；within 为 0 时只认自己
    private func owners(_ sets: [[Int]], within: Int) -> [Int] {
        var own = [Int](repeating: -1, count: Puppet.M), gap = own, q = [Int](), h = 0
        for (k, s) in sets.enumerated() { for i in s { own[i] = k; gap[i] = 0; q.append(i) } }
        while h < q.count { let i = q[h]; h += 1; if gap[i] < within { for j in Puppet.near(i) where own[j] < 0 { own[j] = own[i]; gap[j] = gap[i] + 1; q.append(j) } } }
        return own
    }

    /// 眼睛想挪这么多，不出脸能挪多少
    func glance(_ g: V) -> V {
        let far = simd_length(g); guard far > 0 else { return g }
        let t = (atan2(g.y, g.x) / (2 * .pi) + 1) * 16, k = Int(t), u = t - Float(k)
        return g * min(1, (room[k % 16] * (1 - u) + room[(k + 1) % 16] * u) / far)
    }

    /// 每一块各自是一个零件
    var splits: Bool { [.grow, .burst, .relay].contains(move) }

    /// 眼睛落在图形外面的底板上时，图形单独出去会丢下一只眼
    func strayEyes(_ outline: [Float]) -> Bool {
        let n = Relief.n, r = n / Puppet.m
        return !whole && eyes.contains { e in
            [V(-1, 0), V(1, 0), V(0, -1), V(0, 1)].contains { let p = simd_clamp((e.c + $0 * (e.size / 2 + 5)) * Float(r), .zero, V(repeating: Float(n - 1))); return outline[Int(p.y) * n + Int(p.x)] > 0 }
        }
    }

    // MARK: 拆

    /// 拆成零件。own 是原图的颜色，ink 是图形，face 是把轮廓上混进来的底板色去掉后的颜色
    func split(own: [RGB], ink: [Float], face: [RGB]) -> [Relief.Piece] {
        let n = Relief.n, r = n / Puppet.m, N = n * n, near = [-1, 1, -n, n]
        func big(_ o: [Int]) -> [Int] { (0..<N).map { o[($0 / n) / r * Puppet.m + ($0 % n) / r] } }
        switch move {
        case .grow, .burst, .relay:
            let o = big(owners(comps.map { $0.px }, within: 999))
            return comps.indices.map { k in Relief.Piece(colour: face, alpha: (0..<N).map { o[$0] == k ? ink[$0] : 0 }) }
        case .flap:
            // 按颜色认主：身体是 0，翅膀从 1 开始
            let layer = blobs.indices.map { b in wings.firstIndex { $0.blob == b }.map { $0 + 1 } ?? 0 }, near8 = owners(blobs.map { $0.px }, within: 999)
            var mine = [Int](repeating: -1, count: N), q = [Int](), h = 0
            for i in 0..<N where ink[i] > 0.95 {
                let x = i % n / r, y = i / n / r; var best = near8[y*Puppet.m + x], d = Sculptor.dist(own[i], blobs[best].color)
                if d > 0.05 { for yy in max(0, y-1)...min(Puppet.m-1, y+1) { for xx in max(0, x-1)...min(Puppet.m-1, x+1) { let k = near8[yy*Puppet.m + xx], e = Sculptor.dist(own[i], blobs[k].color); if e < d { d = e; best = k } } } }
                if d < 0.14 { mine[i] = layer[best]; q.append(i) }     // 交界上的颜色是混出来的，认不准，归最近的纯色
            }
            while h < q.count { let i = q[h]; h += 1; let x = i % n, y = i / n
                for (ok, j) in [(x > 0, i-1), (x < n-1, i+1), (y > 0, i-n), (y < n-1, i+n)] where ok && mine[j] < 0 { mine[j] = mine[i]; q.append(j) } }
            return (0...wings.count).map { k in
                let d = Relief.distance(Relief.soft(mine.map { $0 == k ? 1 : 0 }, 12)), under: Float = (k == 0 ? 5 : 0.3) / Float(n)    // 身体往翅膀底下垫一点，折起来不露缝
                let a = (0..<N).map { ink[$0] * min(max(0.5 - (d[$0] - under) * Float(n), 0), 1) }
                return Relief.Piece(colour: Relief.bleed(own, (0..<N).map { mine[$0] == k && d[$0] < -2 / Float(n) ? ink[$0] : 0 }), alpha: a)      // 接缝上的颜色是两边混出来的，从里面铺过来
            }
        case .blink:
            var body = (0..<N).map { SIMD4(face[$0] * ink[$0], ink[$0]) }, out = [Relief.Piece]()
            for e in eyes {
                var hole = [Bool](repeating: false, count: N)
                for i in e.px { let x = (i % Puppet.m) * r, y = (i / Puppet.m) * r
                    for yy in max(1, y-9)...min(n-2, y+r+8) { for xx in max(1, x-9)...min(n-2, x+r+8) { hole[yy*n + xx] = true } } }
                let inside = (0..<N).filter { hole[$0] }, was = body
                var ring = SIMD4<Float>.zero, c: Float = 0
                for i in inside { for d in near where !hole[i+d] { ring += body[i+d]; c += 1 } }
                for i in inside { body[i] = ring / max(c, 1) }
                for _ in 0..<700 { for i in inside { body[i] = (body[i-1] + body[i+1] + body[i-n] + body[i+n]) / 4 } }
                var a = [Float](repeating: 0, count: N); let ec = SIMD4(e.color, 1)
                for i in inside { let gap = ec - body[i], len = (gap*gap).sum(); a[i] = len > 0.01 ? Sculptor.smooth(((was[i] - body[i]) * gap).sum() / len, 0.12, 0.9) : 0 }
                out.append(Relief.Piece(colour: .init(repeating: e.color, count: N), alpha: a))
            }
            return [Relief.Piece(colour: (0..<N).map { body[$0].w > 0.02 ? RGB(body[$0].x, body[$0].y, body[$0].z) / body[$0].w : face[$0] }, alpha: body.map { $0.w })] + out
        default: return [Relief.Piece(colour: face, alpha: ink)]
        }
    }
}

import Accelerate
import AppKit
import Metal
import simd

/// 一个图标准备好之后的全部：怎么动、拿什么画
struct Art {
    let puppet: Puppet, relief: Relief, accent: NSColor
    /// 主色的数值
    var tone: SIMD3<Float> { let c = accent.usingColorSpace(.sRGB) ?? .gray; return SIMD3(Float(c.redComponent), Float(c.greenComponent), Float(c.blueComponent)) }
}

/// 交给显卡画的材料：空底板，以及每个零件的颜色和到轮廓的距离
final class Relief {
    typealias RGB = SIMD3<Float>
    typealias C = SIMD4<Float>
    /// 一个零件。颜色向轮廓外延伸过，边上才不会带出底板的颜色
    struct Piece { var colour: [RGB], alpha: [Float] }
    static let n = 256

    let base: MTLTexture, ink: MTLTexture, edge: MTLTexture
    let whole: Bool, rim: Float, tile: Float
    let foot: Float, mid: Float, half: Float        // 图形最低处的高度，左右的正中，半宽
    let boxes: [SIMD4<Float>]       // 每个零件占的方框：中心 xy、半宽、半高
    let thin: [Float]               // 每个零件有多细，够粗的是 0。细笔画整条都是圆边，光要照得平一些才不发灰

    /// base 是没有图形时的底板，不透明度表示哪些地方要盖住原图标；back 是图形围住的洞里看到的颜色；shell 是到图标外形的距离
    init(_ p: Painter, _ pieces: [Piece], base plate: [C], back: [RGB]? = nil, shell: [Float], whole: Bool, rim: Float = 0) {
        let n = Int(Double(plate.count).squareRoot()), all = MTLRegionMake2D(0, 0, n, n)
        self.whole = whole; self.rim = rim; tile = Float(pieces.count)
        func texture(_ f: MTLPixelFormat, _ layers: Int, _ levels: Int) -> MTLTexture {
            let d = MTLTextureDescriptor(); d.textureType = layers > 0 ? .type2DArray : .type2D; d.pixelFormat = f; d.width = n; d.height = n
            d.arrayLength = max(layers, 1); d.mipmapLevelCount = levels; d.usage = .shaderRead; d.storageMode = p.device.supportsFamily(.apple7) ? .shared : .managed
            return p.device.makeTexture(descriptor: d)!
        }
        let base = texture(.rgba8Unorm, 0, 7), ink = texture(.rgba8Unorm, pieces.count + 1, 4), edge = texture(.rg16Float, pieces.count + 1, 1)
        self.base = base; self.ink = ink; self.edge = edge
        func bytes(_ c: [C]) -> [UInt8] {
            var o = [UInt8](repeating: 0, count: n*n*4)
            for i in 0..<n*n { let v = simd_clamp(c[i], .zero, C(repeating: 1)) * 255 + 0.5; for k in 0..<4 { o[i*4+k] = UInt8(v[k]) } }
            return o
        }
        func measure(_ a: [Float], _ b: [Float], _ layer: Int) {
            var full = [Float](repeating: 0, count: n*n*2), half = [UInt16](repeating: 0, count: n*n*2)
            for i in 0..<n*n { full[i*2] = a[i]; full[i*2+1] = b[i] }
            full.withUnsafeMutableBytes { s in half.withUnsafeMutableBytes { t in
                var x = vImage_Buffer(data: s.baseAddress!, height: vImagePixelCount(n), width: vImagePixelCount(n*2), rowBytes: n*8)
                var y = vImage_Buffer(data: t.baseAddress!, height: vImagePixelCount(n), width: vImagePixelCount(n*2), rowBytes: n*4)
                vImageConvert_PlanarFtoPlanar16F(&x, &y, 0) } }
            edge.replace(region: all, mipmapLevel: 0, slice: layer, withBytes: half, bytesPerRow: n*4, bytesPerImage: n*n*4)
        }
        func picture(_ c: [C], _ layer: Int) { ink.replace(region: all, mipmapLevel: 0, slice: layer, withBytes: bytes(c), bytesPerRow: n*4, bytesPerImage: n*n*4) }
        base.replace(region: all, mipmapLevel: 0, withBytes: bytes(plate), bytesPerRow: n*4)
        picture(back.map { $0.map { C($0, 1) } } ?? plate, pieces.count)
        var union = [Float](repeating: 9, count: n*n), least = SIMD2<Float>(repeating: 1), most = -least, boxes = [SIMD4<Float>](), thin = [Float]()
        var maps = [(d: [Float], o: [Float])](repeating: ([], []), count: pieces.count)
        maps.withUnsafeMutableBufferPointer { m in
            nonisolated(unsafe) let m = m
            DispatchQueue.concurrentPerform(iterations: pieces.count) { k in
                let a = pieces[k].alpha, d = whole && k == 0 ? shell : Relief.distance(a); m[k] = (d, whole ? d : Relief.outline(a, d, rim: rim))
            }
        }
        for (k, q) in pieces.enumerated() {
            let (d, o) = maps[k]; picture(zip(q.colour, q.alpha).map { C($0, $1) }, k); measure(d, o, k)
            var lo = SIMD2<Float>(repeating: 1), hi = -lo
            for i in 0..<n*n {
                union[i] = min(union[i], d[i])
                if o[i] < rim { let at = SIMD2(Float(i % n) + 0.5, Float(n - i / n) - 0.5) / Float(n) - 0.5; lo = simd_min(lo, at); hi = simd_max(hi, at) }
            }
            least = simd_min(least, lo); most = simd_max(most, hi); thin.append(max(0, 0.02 / max(-d.min()!, 0.004) - 1))
            boxes.append(SIMD4(lowHalf: (lo + hi) / 2, highHalf: simd_max(hi - lo, .zero) / 2))
        }
        foot = least.y - 0.5 / Float(n); mid = whole ? 0 : (least.x + most.x) / 2; half = (most.x - least.x) / 2; self.boxes = boxes; self.thin = thin
        measure(shell, union, pieces.count)
        let cb = p.queue.makeCommandBuffer()!, e = cb.makeBlitCommandEncoder()!
        e.generateMipmaps(for: ink); e.generateMipmaps(for: base); e.endEncoding(); cb.commit()
    }

    /// 到轮廓的距离，里面为负，单位是图标宽度。先定出每一小段轮廓的确切位置和朝向，再一起往外传，
    /// 斜边和圆边侧过来打光时才没有一道道横纹
    static func distance(_ a: [Float]) -> [Float] {
        let n = Int(Double(a.count).squareRoot())
        var near = [SIMD4<Float>](repeating: .zero, count: n*n), gap = [Float](repeating: 1e9, count: n*n)        // near：最近的那一小段，中点 xy、朝向 xy
        a.withUnsafeBufferPointer { a in near.withUnsafeMutableBufferPointer { near in gap.withUnsafeMutableBufferPointer { gap in
            @inline(__always) func offer(_ s: SIMD4<Float>, _ x: Int, _ y: Int) {
                let dx = Float(x) - s.x, dy = Float(y) - s.y, off = dx*s.z + dy*s.w, along = max(0, abs(dx*s.w - dy*s.z) - 0.5), g = off*off + along*along
                if g < gap[y*n+x] { gap[y*n+x] = g; near[y*n+x] = s }
            }
            /// 从旁边的像素接过来
            @inline(__always) func pass(_ x: Int, _ y: Int, _ dx: Int, _ dy: Int) { let j = (y+dy)*n + x+dx; if x+dx >= 0, x+dx < n, gap[j] < 1e9 { offer(near[j], x, y) } }
            /// 轮廓从 i 和 i+s 之间穿过，离 i 多远。过渡带两头都平了，就把中间盖住的加起来，最准；不然按这两个像素插值。
            /// 量的是两头之间走到了几成，所以边外垫着投影、图标本身半透明都不影响
            func cross(_ i: Int, _ s: Int) -> Float {
                for k in 1...2 where i >= (k+1)*s && i + (k+2)*s < n*n {
                    let from = a[i - k*s], to = a[i + (k+1)*s]
                    if abs(to - from) < 0.4 || abs(a[i - (k+1)*s] - from) > 0.05 || abs(a[i + (k+2)*s] - to) > 0.05 { continue }
                    var sum: Float = 0; for m in -k...k+1 { sum += a[i + m*s] - from }
                    return Float(k) + 1.5 - sum / (to - from)
                }
                return (0.5 - a[i]) / (a[i+s] - a[i])
            }
            func edge(_ x: Int, _ y: Int, _ dx: Int, _ dy: Int) {
                let i = y*n + x, s = dy*n + dx; guard (a[i] < 0.5) != (a[i+s] < 0.5) else { return }
                let k = abs(a[i] - 0.5) < abs(a[i+s] - 0.5) ? i : i+s; var way = SIMD2(Float(dx), Float(dy))
                if k > n, k < n*n - n - 1 {
                    let r = Float(2).squareRoot(), p = a[k+n+1] - a[k-n-1], q = a[k-n+1] - a[k+n-1]
                    let g = SIMD2(p + q + r * (a[k+1] - a[k-1]), p - q + r * (a[k+n] - a[k-n])), len = simd_length(g)
                    if len > 1.5 { way = g / len; if abs(way.x) * Float(dy) + abs(way.y) * Float(dx) > 0.72 { return } }      // 顺着轮廓走的那个方向量不准，另一个方向会量到
                }
                let t = cross(i, s), at = SIMD4(Float(x) + Float(dx) * t, Float(y) + Float(dy) * t, way.x, way.y)
                offer(at, x, y); offer(at, x+dx, y+dy)
            }
            for y in 0..<n-1 { for x in 0..<n-1 { edge(x, y, 1, 0); edge(x, y, 0, 1) } }
            for y in 0..<n {
                for x in 0..<n { pass(x, y, -1, 0); if y > 0 { pass(x, y, 0, -1); pass(x, y, -1, -1); pass(x, y, 1, -1) } }
                for x in stride(from: n-2, through: 0, by: -1) { pass(x, y, 1, 0) }
            }
            for y in stride(from: n-1, through: 0, by: -1) {
                for x in stride(from: n-1, through: 0, by: -1) { pass(x, y, 1, 0); if y < n-1 { pass(x, y, 0, 1); pass(x, y, -1, 1); pass(x, y, 1, 1) } }
                for x in 1..<n { pass(x, y, -1, 0) }
            }
        } } }
        return soft((0..<n*n).map { gap[$0].squareRoot() * (a[$0] < 0.5 ? 1 : -1) / Float(n) }, 4)
    }

    /// 离轮廓 r 以内的地方，边上一个像素宽的过渡
    static func cover(_ d: [Float], _ r: Float = 0) -> [Float] { let n = Float(d.count).squareRoot(); return d.map { min(max(0.5 - ($0 - r) * n, 0), 1) } }

    static func soft(_ a: [Float], _ times: Int) -> [Float] {
        let n = Int(Double(a.count).squareRoot()); var a = a, w = a
        for _ in 0..<times { for step in [1, n] {
            swap(&a, &w)
            w.withUnsafeBufferPointer { w in a.withUnsafeMutableBufferPointer { a in for k in n+1..<n*n-n-1 { a[k] = (w[k-step] + 2 * w[k] + w[k+step]) / 4 } } }
        } }
        return a
    }

    /// 从一个像素出发，走遍 ok 的地方
    private static func flood(_ s: Int, _ n: Int, _ seen: inout [Bool], _ ok: (Int) -> Bool) -> [Int] {
        var q = [s], h = 0; seen[s] = true
        while h < q.count { let i = q[h]; h += 1; let x = i % n, y = i / n
            if x > 0, !seen[i-1], ok(i-1) { seen[i-1] = true; q.append(i-1) }
            if x < n-1, !seen[i+1], ok(i+1) { seen[i+1] = true; q.append(i+1) }
            if y > 0, !seen[i-n], ok(i-n) { seen[i-n] = true; q.append(i-n) }
            if y < n-1, !seen[i+n], ok(i+n) { seen[i+n] = true; q.append(i+n) }
        }
        return q
    }

    /// 站出来时的外轮廓：图形围住的地方填实，看到的是底板，不是背后的桌面。
    /// 差一点没围上的也填，但里面要比口子宽得多，否则只是两块之间的缝。带描边的图形，两边描边快碰上的窄缝也填平
    static func outline(_ a: [Float], _ d: [Float], rim: Float) -> [Float] {
        let n = Int(Double(d.count).squareRoot()), door: Float = 0.026, least = rim > 0 ? door : 1.6 * door
        var full = a, core = [Float](repeating: 0, count: n*n), wide = [Bool](repeating: false, count: n*n), open = wide
        _ = flood(0, n, &wide) { d[$0] > door }
        for s in d.indices where d[s] > door && !wide[s] {
            let room = flood(s, n, &wide) { d[$0] > door }
            if room.contains(where: { d[$0] > least }) { for i in room { core[i] = 1 } }
        }
        if core.contains(1) { full = zip(full, cover(distance(core), door)).map { max($0, $1) } }
        _ = flood(0, n, &open) { full[$0] < 0.5 }
        for i in full.indices where !open[i] && full[i] < 0.5 { full[i] = 1 }
        guard rim > 0 else { return full == a ? d : distance(full) }
        let near = 1.3 * rim; full = zip(full, cover(distance(cover(distance(full), near)), -near)).map { max($0, $1) }
        let g = distance(full); open = [Bool](repeating: false, count: n*n); _ = flood(0, n, &open) { g[$0] > rim }
        let slit = g.indices.map { g[$0] > rim && !open[$0] ? Float(1) : 0 }       // 加上描边以后才围起来的
        return slit.contains(1) ? distance(zip(full, cover(distance(slit), 1.5 * rim)).map { max($0, $1) }) : g
    }

    /// 图形里和底板颜色相近的地方会切得一块有一块没有。围住的洞如果边界含糊，或者只是一条细线，那里本来就是图形，补成实的
    static func mend(_ a: [Float], _ c: [RGB], rim: Float) -> [Float] {
        let n = Int(Double(a.count).squareRoot()), px = 1 / Float(n), d = distance(a), o = outline(a, d, rim: rim)
        var out = a, seen = [Bool](repeating: false, count: n*n)
        _ = flood(0, n, &seen) { a[$0] < 0.5 && o[$0] >= 0 }
        for s in d.indices where a[s] < 0.5 && !seen[s] {
            let hole = flood(s, n, &seen) { a[$0] < 0.5 }; var line = 0, vague = 0
            for i in hole where [1, -1, n, -n].contains(where: { a[i+$0] >= 0.5 }) {
                line += 1
                if [3, 3*n, 2*n+2, 2*n-2].allSatisfy({ Sculptor.dist(c[i-$0], c[i+$0]) < 0.13 }) { vague += 1 }
            }
            if vague * 20 > line || !hole.contains(where: { d[$0] > 1.5 * px }) {
                for i in hole { for y in -3...3 { for x in -3...3 where o[i + y*n + x] < -1.5 * px { out[i + y*n + x] = 1 } } }
            }
        }
        return out
    }

    /// 轮廓上的像素混了底板的颜色：只信里面一点的，向外铺开
    static func bleed(_ c: [RGB], _ a: [Float]) -> [RGB] {
        let n = Int(Double(a.count).squareRoot()), d = distance(a), px = 1 / Float(n)
        var o = c, seed = [Bool](repeating: false, count: n*n), ring = [Int]()
        for i in 0..<n*n where a[i] > 0.97 && d[i] < -1.2 * px || d[i] < -2.2 * px { seed[i] = true; ring.append(i) }
        for i in 0..<n*n where a[i] > 0.97 && !seed[i] {     // 细线里没有够深的像素
            let x = i % n, y = i / n
            if x > 2, y > 2, x < n-3, y < n-3, ![-3, 3, -3*n, 3*n, -2*n-2, -2*n+2, 2*n-2, 2*n+2].contains(where: { seed[i+$0] }) { seed[i] = true; ring.append(i) }
        }
        if ring.isEmpty { for i in 0..<n*n where a[i] > 0.4 { seed[i] = true; ring.append(i) } }
        // 一圈一圈往外，每个像素取已有邻居的平均，渐变色才不会拉出条纹
        var sum = [C](repeating: .zero, count: n*n)
        while !ring.isEmpty {
            var next = [Int]()
            for i in ring { let x = i % n, y = i / n, c = C(o[i], 1)
                for yy in max(0, y-1)...min(n-1, y+1) { for xx in max(0, x-1)...min(n-1, x+1) { let j = yy*n + xx; if !seed[j] { if sum[j].w == 0 { next.append(j) }; sum[j] += c } } } }
            for j in next { o[j] = RGB(sum[j].x, sum[j].y, sum[j].z) / sum[j].w; seed[j] = true }
            ring = next
        }
        return o
    }
}

extension Art {
    init(_ image: NSImage, _ p: Painter) {
        let n = Relief.n, N = n * n, k = Sculptor.n / n
        func small<T: SIMD>(_ at: (Int) -> T) -> [T] where T.Scalar == Float {
            (0..<N).map { i in var s = T.zero; for y in 0..<k { for x in 0..<k { s += at((i / n * k + y) * Sculptor.n + i % n * k + x) } }; return s / Float(k*k) }
        }
        var cut = Sculptor.cut(image), puppet = Puppet(cut)
        let px = small { (i: Int) -> SIMD4<Float> in SIMD4(Float(cut.px[i*4]), Float(cut.px[i*4+1]), Float(cut.px[i*4+2]), Float(cut.px[i*4+3])) / 255 }
        let own = px.map { $0.w > 0.02 ? SIMD3($0.x, $0.y, $0.z) / $0.w : .zero }, shell = Relief.distance(px.map { $0.w }), outer = Relief.cover(shell)
        var face = own, ink = outer, plate = own, back: [SIMD3<Float>]?, cover = [Float](repeating: 0, count: N), rim: Float = 0
        if var rough = cut.ink.map({ r in small { SIMD2(r[$0], 0) }.map { $0.x } }) {
            plate = small { cut.plate[$0] }
            // 黑白的图形离开底板就认不出是谁，留一圈底板的颜色
            var sat: Float = 0, c: Float = 0
            for i in 0..<N where rough[i] > 0.9 { sat += own[i].max() - own[i].min(); c += 1 }
            if sat / max(c, 1) < 0.3 { rim = 0.016 }
            rough = Relief.mend(rough, own, rim: rim); face = Relief.bleed(own, rough)
            // 边上的像素是图形和底板混出来的，按颜色算回图形占多少，轮廓才没有锯齿
            let d = Relief.distance(rough), edge = 2.6 / Float(n); ink = rough
            for i in 0..<N where d[i] < edge {
                let g = face[i] - plate[i], len = (g * g).sum()
                if d[i] < -edge { ink[i] = 1 } else if len > 0.03 { ink[i] = min(max(((own[i] - plate[i]) * g).sum() / len, 0), 1) }
            }
            let fine = Relief.distance(ink), line = Relief.outline(ink, fine, rim: rim)
            if puppet.strayEyes(line) { cut.ink = nil; puppet = Puppet(cut); face = own; ink = outer; plate = own; rim = 0 }
            else {
                // 洞里看到的是图标原来的画面，去掉边上混进来的图形颜色
                let gap = (0..<N).map { line[$0] < 0 && fine[$0] > 0 ? 1 - ink[$0] : 0 }
                if gap.contains(where: { $0 > 0.5 }) { let seen = Relief.bleed(own, gap); back = (0..<N).map { line[$0] < 0 ? seen[$0] : plate[$0] } }
                // 图形投在底板上的淡影也要盖掉，否则图形一动原地会留一圈
                for i in 0..<N where d[i] < 0.1 {
                    let l = plate[i].sum(), dark = (l - own[i].sum()) / max(l, 0.1)
                    cover[i] = max(1 - Sculptor.smooth(d[i], 0.018, 0.032), Sculptor.smooth(dark, 0.008, 0.03) * (1 - Sculptor.smooth(dark, 0.3, 0.45)) * (1 - Sculptor.smooth(d[i], 0.08, 0.1))) * outer[i]
                }
            }
        }
        if puppet.whole { face = Relief.bleed(own, outer) }
        self.puppet = puppet
        relief = Relief(p, puppet.split(own: own, ink: ink, face: face), base: zip(plate, cover).map { SIMD4($0, $1) }, back: back, shell: shell, whole: puppet.whole, rim: rim)
        accent = Art.accent(face, ink)
    }

    /// 图形的主色：越鲜艳的像素权重越大；黑白图形返回灰色
    private static func accent(_ c: [SIMD3<Float>], _ a: [Float]) -> NSColor {
        var bins = [Int: (SIMD3<Float>, Float)]()
        for i in a.indices where a[i] > 0.9 {
            let sat = c[i].max() - c[i].min(); if sat < 0.25 { continue }
            let k = Int(c[i].x*3.99)*16 + Int(c[i].y*3.99)*4 + Int(c[i].z*3.99), b = bins[k] ?? (.zero, 0)
            bins[k] = (b.0 + c[i]*sat, b.1 + sat)
        }
        guard let b = bins.values.max(by: { $0.1 < $1.1 }), b.1 > 150 else { return .systemGray }
        let v = b.0 / b.1
        return NSColor(srgbRed: CGFloat(v.x), green: CGFloat(v.y), blue: CGFloat(v.z), alpha: 1)
    }
}

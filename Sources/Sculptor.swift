import AppKit

/// 图形里互不相连的一块，可以单独动
struct Part {
    let front: CGImage, side: CGImage, bare: CGImage
    let box: CGRect   // 占整图的比例，原点在左下
}

/// 把应用图标拆成「图形」和「空底板」。拆不开时（照片式图标等）整块图标出场。
struct Sculpture {
    let front: CGImage      // 图形，带一圈底板颜色的描边，放在任何壁纸上都看得清
    let side: CGImage       // 侧面，用来叠出厚度
    let emptyTile: CGImage  // 挖掉图形后的底板；整块出场时是一块同形状的灰底
    let foot: CGFloat       // 图形最低处离图片底边的比例，用来让它踩在卡片上
    var bare: CGImage? = nil        // 只有图形、不带描边，放回底板上看不出接缝
    var cleanTile: CGImage? = nil   // 没有图形痕迹的底板；原位小动作时垫在下面，整块图标没有
    var symmetry = 0        // 转多少分之一圈后和原来一样；0 表示转不回来
    var parts: [Part] = []  // 只有一块时为空
    var accent = NSColor.systemGray
}

enum Sculptor {
    static let n = 512
    typealias RGB = SIMD3<Float>

    static func bitmap(_ image: NSImage) -> [UInt8] {
        var px = [UInt8](repeating: 0, count: n * n * 4)
        px.withUnsafeMutableBytes { buf in
            let ctx = CGContext(data: buf.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.interpolationQuality = .high
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
            image.draw(in: NSRect(x: 0, y: 0, width: n, height: n))
            NSGraphicsContext.restoreGraphicsState()
        }
        return px
    }

    static func cgImage(_ px: [UInt8]) -> CGImage {
        let p = CGDataProvider(data: Data(px) as CFData)!
        return CGImage(width: n, height: n, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: n * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: p, decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
    }

    static func dist(_ a: RGB, _ b: RGB) -> Float { let d = a - b; return (d * d).sum().squareRoot() }

    /// 对二值图做距离扩张：返回每个像素到最近 true 像素的近似距离（3-4 倒角）。
    static func distance(to mask: [Bool]) -> [Float] {
        var d = mask.map { $0 ? Float(0) : Float(1e6) }
        let s = Float(1.4142)
        for y in 0..<n { for x in 0..<n {
            let i = y * n + x; var v = d[i]
            if x > 0 { v = min(v, d[i-1] + 1) }
            if y > 0 { v = min(v, d[i-n] + 1); if x > 0 { v = min(v, d[i-n-1] + s) }; if x < n-1 { v = min(v, d[i-n+1] + s) } }
            d[i] = v
        } }
        for y in stride(from: n-1, through: 0, by: -1) { for x in stride(from: n-1, through: 0, by: -1) {
            let i = y * n + x; var v = d[i]
            if x < n-1 { v = min(v, d[i+1] + 1) }
            if y < n-1 { v = min(v, d[i+n] + 1); if x > 0 { v = min(v, d[i+n-1] + s) }; if x < n-1 { v = min(v, d[i+n+1] + s) } }
            d[i] = v
        } }
        return d
    }

    /// 由已知的底板像素向内平滑补全，得到「没有图形时底板应有的颜色」。
    static func inpaint(_ c: [RGB], known: [Bool]) -> [RGB] {
        let m = 64, k = n / m
        var g = [RGB](repeating: .zero, count: m * m), fixed = [Bool](repeating: false, count: m * m)
        var mean = RGB.zero, cnt: Float = 0
        for y in 0..<m { for x in 0..<m {
            var s = RGB.zero, w: Float = 0
            for yy in 0..<k { for xx in 0..<k { let i = (y*k+yy)*n + x*k+xx; if known[i] { s += c[i]; w += 1 } } }
            if w > 0 { g[y*m+x] = s / w; fixed[y*m+x] = true; mean += s / w; cnt += 1 }
        } }
        mean /= max(cnt, 1)
        for i in 0..<m*m where !fixed[i] { g[i] = mean }
        for _ in 0..<500 { for y in 0..<m { for x in 0..<m where !fixed[y*m+x] {
            g[y*m+x] = (g[y*m+max(x-1,0)] + g[y*m+min(x+1,m-1)] + g[max(y-1,0)*m+x] + g[min(y+1,m-1)*m+x]) / 4
        } } }
        var out = [RGB](repeating: .zero, count: n * n)
        for y in 0..<n { for x in 0..<n {
            let fx = min(max((Float(x)+0.5)/Float(k)-0.5, 0), Float(m-1)), fy = min(max((Float(y)+0.5)/Float(k)-0.5, 0), Float(m-1))
            let x0 = Int(fx), y0 = Int(fy), x1 = min(x0+1, m-1), y1 = min(y0+1, m-1)
            let tx = fx - Float(x0), ty = fy - Float(y0)
            let a = g[y0*m+x0]*(1-tx) + g[y0*m+x1]*tx, b = g[y1*m+x0]*(1-tx) + g[y1*m+x1]*tx
            out[y*n+x] = a*(1-ty) + b*ty
        } }
        return out
    }

    static func smooth(_ x: Float, _ a: Float, _ b: Float) -> Float { let t = min(max((x-a)/(b-a), 0), 1); return t*t*(3-2*t) }

    static func write(_ px: inout [UInt8], _ i: Int, _ c: RGB, _ a: Float) {
        for k in 0..<3 { px[i*4+k] = UInt8(min(max(c[k]*a, 0), 1) * 255) }
        px[i*4+3] = UInt8(min(max(a, 0), 1) * 255)
    }

    /// 屏幕上最多显示 232 像素，缓存小图即可
    static func small(_ im: CGImage) -> CGImage {
        let m = 256
        let ctx = CGContext(data: nil, width: m, height: m, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.interpolationQuality = .high
        ctx.draw(im, in: CGRect(x: 0, y: 0, width: m, height: m))
        return ctx.makeImage()!
    }

    /// 每个像素归最近的零件（多源扩散）
    static func nearest(_ comps: [[Int]]) -> [Int] {
        var o = [Int](repeating: -1, count: n*n), q = [Int]()
        for (k, c) in comps.enumerated() { for i in c { o[i] = k; q.append(i) } }
        var h = 0
        while h < q.count {
            let i = q[h]; h += 1; let x = i % n, y = i / n
            if x > 0, o[i-1] < 0 { o[i-1] = o[i]; q.append(i-1) }
            if x < n-1, o[i+1] < 0 { o[i+1] = o[i]; q.append(i+1) }
            if y > 0, o[i-n] < 0 { o[i-n] = o[i]; q.append(i-n) }
            if y < n-1, o[i+n] < 0 { o[i+n] = o[i]; q.append(i+n) }
        }
        return o
    }

    /// 绕中心转 1/k 圈后形状和颜色都对得上，就是 k 重对称（风车是 5）
    static func symmetry(_ c: [RGB], _ mask: [Bool]) -> Int {
        let q = Float(n) / 2
        for k in stride(from: 10, through: 3, by: -1) {
            let a = 2 * Float.pi / Float(k), ca = cos(a), sa = sin(a)
            var bad: Float = 0, all: Float = 0
            for y in stride(from: 0, to: n, by: 4) { for x in stride(from: 0, to: n, by: 4) {
                let dx = Float(x) - q, dy = Float(y) - q
                let u = Int(q + dx*ca - dy*sa), v = Int(q + dx*sa + dy*ca)
                guard u >= 0, v >= 0, u < n, v < n else { continue }
                let i = y*n + x, j = v*n + u
                if !mask[i] && !mask[j] { continue }
                all += 1; bad += mask[i] != mask[j] ? 1 : min(1, dist(c[i], c[j]) * 2)
            } }
            if all > 0, bad / all < 0.17 { return k }
        }
        return 0
    }

    /// 图形的主色：越鲜艳的像素权重越大；黑白图形返回灰色
    static func accent(_ c: [RGB], _ mask: [Bool]) -> NSColor {
        var bins = [Int: (RGB, Float)]()
        for i in stride(from: 0, to: n*n, by: 3) where mask[i] {
            let sat = c[i].max() - c[i].min(); if sat < 0.25 { continue }
            let k = Int(c[i].x*3.99)*16 + Int(c[i].y*3.99)*4 + Int(c[i].z*3.99), b = bins[k] ?? (.zero, 0)
            bins[k] = (b.0 + c[i]*sat, b.1 + sat)
        }
        guard let b = bins.values.max(by: { $0.1 < $1.1 }), b.1 > 200 else { return .systemGray }
        let v = b.0 / b.1
        return NSColor(srgbRed: CGFloat(v.x), green: CGFloat(v.y), blue: CGFloat(v.z), alpha: 1)
    }

    static func foot(_ px: [UInt8]) -> CGFloat {
        for y in stride(from: n - 1, through: 0, by: -1) where (0..<n).contains(where: { px[(y*n + $0)*4 + 3] > 200 }) { return CGFloat(n - 1 - y) / CGFloat(n) }
        return 0
    }

    static func whole(_ px: [UInt8]) -> Sculpture {
        var side = [UInt8](repeating: 0, count: px.count)
        for i in 0..<n*n { let a = Float(px[i*4+3]) / 255; if a > 0.6 {
            write(&side, i, RGB(Float(px[i*4]), Float(px[i*4+1]), Float(px[i*4+2])) / 255 * 0.62, 1) } }
        var gone = [UInt8](repeating: 0, count: px.count)
        for i in 0..<n*n { let a = Float(px[i*4+3]) / 255; if a > 0.6 { write(&gone, i, RGB(repeating: 0.5), smooth(a, 0.6, 1)) } }
        var out = Sculpture(front: small(cgImage(px)), side: small(cgImage(side)), emptyTile: small(cgImage(gone)), foot: foot(px))
        var c = [RGB](repeating: .zero, count: n*n), m = [Bool](repeating: false, count: n*n)
        for i in 0..<n*n where px[i*4+3] > 240 { c[i] = RGB(Float(px[i*4]), Float(px[i*4+1]), Float(px[i*4+2])) / 255; m[i] = true }
        out.accent = accent(c, m)
        return out
    }

    static func sculpt(_ image: NSImage, keepWhole: Bool = false) -> Sculpture {
        let px = bitmap(image), N = n * n
        if keepWhole { return whole(px) }
        var c = [RGB](repeating: .zero, count: N), outside = [Bool](repeating: true, count: N)
        for i in 0..<N {
            let a = Float(px[i*4+3]) / 255
            if a > 0.95 { outside[i] = false; c[i] = RGB(Float(px[i*4]), Float(px[i*4+1]), Float(px[i*4+2])) / 255 / a }
        }
        // 避开底板边缘的高光
        for i in 0..<n { outside[i] = true; outside[N-n+i] = true; outside[i*n] = true; outside[i*n+n-1] = true }
        let edge = distance(to: outside)
        let rim: Float = 16
        let area = edge.reduce(0) { $0 + ($1 > rim ? 1 : 0) }
        guard area > N / 4 else { return whole(px) }

        // 边缘一圈里最多的颜色视为底板色，从那里向内生长
        var bins = [Int: Int]()
        let ring = (0..<N).filter { edge[$0] > rim && edge[$0] <= rim + 3 }
        func bin(_ v: RGB) -> Int { Int(v.x*7.99)*64 + Int(v.y*7.99)*8 + Int(v.z*7.99) }
        for i in ring { bins[bin(c[i]), default: 0] += 1 }
        guard let top = bins.max(by: { $0.value < $1.value })?.key else { return whole(px) }
        let base = RGB(Float(top/64), Float(top/8%8), Float(top%8)) / 8 + 0.0625
        var bg = [Bool](repeating: false, count: N), queue = ring.filter { dist(c[$0], base) < 0.42 }
        for i in queue { bg[i] = true }
        var h = 0
        while h < queue.count {
            let i = queue[h]; h += 1
            for j in [i-1, i+1, i-n, i+n] where !bg[j] && edge[j] > rim && dist(c[i], c[j]) < 0.022 && dist(c[j], base) < 0.42 { bg[j] = true; queue.append(j) }
        }
        // 图形铺到边缘的图标没有完整底板，拆开会残缺
        guard ring.filter({ !bg[$0] }).count < ring.count / 10 else { return whole(px) }
        let plate = inpaint(c, known: bg)

        var alpha = [Float](repeating: 0, count: N), solid = [Bool](repeating: false, count: N)
        for i in 0..<N where edge[i] > rim && !bg[i] { alpha[i] = smooth(dist(c[i], plate[i]), 0.07, 0.28); solid[i] = alpha[i] > 0.5 }
        // 去掉零碎小块
        var seen = [Bool](repeating: false, count: N), total = 0, comps = [[Int]]()
        for s in 0..<N where solid[s] && !seen[s] {
            var comp = [s]; seen[s] = true; var k = 0
            while k < comp.count { let i = comp[k]; k += 1
                for j in [i-1, i+1, i-n, i+n] where solid[j] && !seen[j] { seen[j] = true; comp.append(j) } }
            if comp.count < area / 700 { for i in comp { solid[i] = false } } else { total += comp.count; comps.append(comp) }
        }
        let share = Float(total) / Float(area)
        guard share > 0.035, share < 0.74 else { return whole(px) }

        let near = distance(to: solid)
        let w: Float = 15
        var front = [UInt8](repeating: 0, count: N*4), side = front, bare = front, empty = px, clean = px
        for i in 0..<N {
            let shell = 1 - smooth(near[i], w - 1.5, w + 0.5)
            if shell > 0 {
                let a = near[i] < 4 ? alpha[i] : 0
                write(&front, i, plate[i]*(1-a) + c[i]*a, shell)
                if a > 0 { write(&bare, i, c[i], a) }
                let lum = plate[i].sum() / 3
                write(&side, i, lum < 0.3 ? plate[i]*0.6 + 0.2 : plate[i]*0.68, shell)
            }
            // 挖空：图形处换成底板色，并压暗一点形成凹槽
            if edge[i] > rim - 6 {
                let hole = 1 - smooth(near[i], 3, 7)
                if hole > 0 {
                    let lum = plate[i].sum() / 3
                    let pit = lum < 0.3 ? plate[i] + 0.07 : plate[i]*0.9
                    write(&clean, i, c[i]*(1-hole) + plate[i]*hole, 1)
                    write(&empty, i, c[i]*(1-hole) + pit*hole, 1)
                }
            }
        }
        var out = Sculpture(front: small(cgImage(front)), side: small(cgImage(side)), emptyTile: small(cgImage(empty)), foot: foot(front))
        out.accent = accent(c, solid)
        out.cleanTile = small(cgImage(clean)); out.bare = small(cgImage(bare)); out.symmetry = symmetry(c, solid)
        comps.sort { $0.count > $1.count }
        let kept = comps.prefix(9).filter { $0.count > total / 60 }
        if kept.count > 1 {
            let owner = nearest(kept.map { $0 })
            for (k, comp) in kept.enumerated() {
                var f = [UInt8](repeating: 0, count: N*4), sd = f, br = f
                for i in 0..<N where owner[i] == k { for b in 0..<4 { f[i*4+b] = front[i*4+b]; sd[i*4+b] = side[i*4+b]; br[i*4+b] = bare[i*4+b] } }
                let xs = comp.map { $0 % n }, ys = comp.map { $0 / n }, q = CGFloat(n)
                let x0 = CGFloat(xs.min()!), x1 = CGFloat(xs.max()! + 1), y0 = CGFloat(ys.min()!), y1 = CGFloat(ys.max()! + 1)
                out.parts.append(Part(front: small(cgImage(f)), side: small(cgImage(sd)), bare: small(cgImage(br)), box: CGRect(x: x0/q, y: 1 - y1/q, width: (x1-x0)/q, height: (y1-y0)/q)))
            }
            out.parts.sort { $0.box.midX < $1.box.midX }
        }
        return out
    }
}

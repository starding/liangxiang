import AppKit

/// 从图标里拆出来的东西：原图、图形、没有图形时的底板。
/// 拆不开时（照片式图标、图形铺满边缘等）ink 为 nil，整块图标一起动。
struct Cut {
    var px: [UInt8]         // 预乘的 RGBA，边长 Sculptor.n
    var ink: [Float]?       // 图形的不透明度
    var plate: [SIMD3<Float>] = []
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
        for _ in 0..<120 { for y in 0..<m { for x in 0..<m where !fixed[y*m+x] {       // 每次多走一点，收敛快得多
            let near = (g[y*m+max(x-1,0)] + g[y*m+min(x+1,m-1)] + g[max(y-1,0)*m+x] + g[min(y+1,m-1)*m+x]) / 4
            g[y*m+x] += (near - g[y*m+x]) * 1.88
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

    static func cut(_ image: NSImage) -> Cut {
        let px = bitmap(image), N = n * n, whole = Cut(px: px, ink: nil)
        var c = [RGB](repeating: .zero, count: N), outside = [Bool](repeating: true, count: N), lo = SIMD2(n, n), hi = SIMD2(0, 0)
        for i in 0..<N {
            let a = Float(px[i*4+3]) / 255
            if a > 0.95 {
                outside[i] = false; c[i] = RGB(Float(px[i*4]), Float(px[i*4+1]), Float(px[i*4+2])) / 255 / a
                let p = SIMD2(i % n, i / n); lo = pointwiseMin(lo, p); hi = pointwiseMax(hi, p)
            }
        }
        // 文件夹之类不是一块方形底板，上面的图案离不开它
        guard hi.x > lo.x, abs((hi.x - lo.x) - (hi.y - lo.y)) < n / 25 else { return whole }
        // 避开底板边缘的高光
        for i in 0..<n { outside[i] = true; outside[N-n+i] = true; outside[i*n] = true; outside[i*n+n-1] = true }
        let edge = distance(to: outside)
        let rim: Float = 16
        let area = edge.reduce(0) { $0 + ($1 > rim ? 1 : 0) }
        guard area > N / 4 else { return whole }

        // 边缘一圈里最多的颜色视为底板色，从那里向内生长
        var bins = [Int: Int]()
        let ring = (0..<N).filter { edge[$0] > rim && edge[$0] <= rim + 3 }
        func bin(_ v: RGB) -> Int { Int(v.x*7.99)*64 + Int(v.y*7.99)*8 + Int(v.z*7.99) }
        for i in ring { bins[bin(c[i]), default: 0] += 1 }
        guard let top = bins.max(by: { $0.value < $1.value })?.key else { return whole }
        let base = RGB(Float(top/64), Float(top/8%8), Float(top%8)) / 8 + 0.0625
        var bg = [Bool](repeating: false, count: N), queue = ring.filter { dist(c[$0], base) < 0.42 }
        for i in queue { bg[i] = true }
        var h = 0
        while h < queue.count {
            let i = queue[h]; h += 1
            for j in [i-1, i+1, i-n, i+n] where !bg[j] && edge[j] > rim && dist(c[i], c[j]) < 0.022 && dist(c[j], base) < 0.42 { bg[j] = true; queue.append(j) }
        }
        // 图形铺到边缘的图标没有完整底板，拆开会残缺
        guard ring.filter({ !bg[$0] }).count < ring.count / 10 else { return whole }
        var plate = inpaint(c, known: bg)

        var alpha = [Float](repeating: 0, count: N), solid = [Bool](repeating: false, count: N)
        for i in 0..<N where edge[i] > rim && !bg[i] { alpha[i] = smooth(dist(c[i], plate[i]), 0.07, 0.28); solid[i] = alpha[i] > 0.5 }
        // 零碎的小块、细边、碰到底板边缘的花纹，都留在底板上
        var seen = [Bool](repeating: false, count: N), total = 0
        for s in 0..<N where solid[s] && !seen[s] {
            var comp = [s], touches = false, thick = false; seen[s] = true; var k = 0
            while k < comp.count { let i = comp[k]; k += 1; if edge[i] < rim + 3 { touches = true }
                if solid[i-2], solid[i+2], solid[i-2*n], solid[i+2*n] { thick = true }
                for j in [i-1, i+1, i-n, i+n] where solid[j] && !seen[j] { seen[j] = true; comp.append(j) } }
            if comp.count < area / 700 || touches || !thick { for i in comp { solid[i] = false } } else { total += comp.count }
        }
        let share = Float(total) / Float(area)
        guard share > 0.035, share < 0.74 else { return whole }

        // 照片式的图标，图形是慢慢融进底板的，分出来的边界不可信
        var line = 0, vague = 0
        for i in 0..<N where solid[i] && !(solid[i-1] && solid[i+1] && solid[i-n] && solid[i+n]) {
            line += 1
            if [5, 5*n, 4*n+4, 4*n-4].allSatisfy({ dist(c[i-$0], c[i+$0]) < 0.13 }) { vague += 1 }
        }
        if vague * 15 > line { return whole }

        let near = distance(to: solid)
        for i in 0..<N where near[i] >= 4 { alpha[i] = 0 }
        // 图形旁边的底板带着它投下的淡影，离远一点取色才干净
        let far = (0..<N).map { bg[$0] && near[$0] > 46 }
        if far.reduce(0, { $0 + ($1 ? 1 : 0) }) > area / 8 { plate = inpaint(c, known: far) }
        return Cut(px: px, ink: alpha, plate: plate)
    }
}

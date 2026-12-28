import AppKit
import Metal
import QuartzCore
import simd

/// 一个零件这一刻的样子。和着色器里的 Limb 一一对应
struct Limb {
    var inv = matrix_identity_float4x4      // 画面 → 零件
    var bend = SIMD4<Float>.zero            // 摆尾：起点 xy、方向 xy；对折：x 是折线
    var wave = SIMD4<Float>.zero            // 摆尾：幅度、相位、长度、拖后
    var grow = SIMD4<Float>.zero            // 伸长：底边 y、原高、伸多少、端头高
    var box = SIMD4<Float>.zero             // 占的方框：中心 xy、半宽、半高
    var ball = SIMD4<Float>.zero            // 包住它的球，离得远时不用细算
    var slice: Float = 0, step: Float = 1   // 第几层；变形后距离会偏大，步子要按比例缩小
    var pad: Float = 0, fold: Float = 0     // 比别的零件高出多少；对折的角度
    var thin = SIMD4<Float>.zero            // 有多细，细的光照得平一些
}

/// 一次绘制的布置。和着色器里的 Scene 一一对应
struct Scene {
    var place = SIMD4<Float>.zero                       // 中心 xy（像素，左下为原点）、一个单位多少像素、四周画到多远
    var light = SIMD4<Float>(-0.38, 0.78, 0.9, 1)       // 光从哪来；最后一位是光影多少
    var badge = SIMD4<Float>.zero                       // 角标：中心 xy、半宽、圆角
    var eye: Float = 4.5, alpha: Float = 1, shadow: Float = 1
    var rim: Float = 0, thick: Float = 0.018, round: Float = 0.010, boss: Float = 0.006
    var pit: Float = 0, tile: Float = 0
    var body: Float = 1         // 玻璃有多浓，1 是不透
    var count: Int32 = 0, whole: Int32 = 0
}

/// 珠子、水滴、雾、影子
struct Speck {
    enum Kind: Float { case ball, water, puff, shade }
    var at = SIMD4<Float>.zero          // 中心 xy、半径 xy（像素）
    var colour = SIMD4<Float>.one
    var look = SIMD4<Float>.zero        // 方向、种类

    init(_ kind: Kind, _ p: SIMD2<Float>, _ r: SIMD2<Float>, _ c: SIMD3<Float> = .zero, alpha: Float = 1, turn: Float = 0) {
        at = SIMD4(lowHalf: p, highHalf: r); colour = SIMD4(c, alpha); look = SIMD4(turn, kind.rawValue, 0, 0)
    }
}

enum Stroke {
    case inlay(Scene, [Limb], Relief)       // 图标里：浮在底板上的薄片
    case statue(Scene, [Limb], Relief)      // 站出来：有厚度的实物
    case specks([Speck])

    func faded(_ k: Float) -> Stroke {
        switch self {
        case .inlay(var s, let l, let r): s.alpha *= k; return .inlay(s, l, r)
        case .statue(var s, let l, let r): s.alpha *= k; return .statue(s, l, r)
        case .specks(let p): return .specks(p.map { var q = $0; q.colour.w *= k; return q })
        }
    }
}

/// 所有动的东西都由它画
final class Painter {
    static let shared: Painter? = MTLCreateSystemDefaultDevice().flatMap(Painter.init)
    static let most = 4096 / MemoryLayout<Limb>.stride      // 随画随传的数据一次最多 4 KB，零件不能再多
    let device: MTLDevice, queue: MTLCommandQueue
    private let inlay: MTLRenderPipelineState, statue: MTLRenderPipelineState, speck: MTLRenderPipelineState

    private init?(_ d: MTLDevice) {
        guard let q = d.makeCommandQueue(), let lib = try? d.makeLibrary(source: shader, options: nil) else { return nil }
        func pipe(_ v: String, _ f: String) -> MTLRenderPipelineState? {
            let p = MTLRenderPipelineDescriptor(); p.vertexFunction = lib.makeFunction(name: v); p.fragmentFunction = lib.makeFunction(name: f)
            for i in 0...1 {        // 第二张是图形的轮廓，只有站出来的图形往上画
                let c = p.colorAttachments[i]!; c.pixelFormat = .bgra8Unorm; c.isBlendingEnabled = true; c.writeMask = i == 0 || f == "statue" ? .all : []
                c.sourceRGBBlendFactor = .one; c.sourceAlphaBlendFactor = .one; c.destinationRGBBlendFactor = .oneMinusSourceAlpha; c.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            }
            return try? d.makeRenderPipelineState(descriptor: p)
        }
        guard let a = pipe("cover", "inlay"), let b = pipe("cover", "statue"), let c = pipe("scatter", "speck") else { return nil }
        device = d; queue = q; inlay = a; statue = b; speck = c
    }

    func layer(scale: CGFloat) -> CAMetalLayer {
        let l = CAMetalLayer(); l.device = device; l.pixelFormat = .bgra8Unorm; l.isOpaque = false; l.contentsScale = scale
        l.colorspace = CGColorSpace(name: CGColorSpace.sRGB); l.presentsWithTransaction = true
        return l
    }

    /// 和同一次事务里的图层变化一起上屏。mask 是图形的轮廓
    func paint(_ s: [Stroke], on l: CAMetalLayer, mask m: CAMetalLayer? = nil) {
        guard let d = l.nextDrawable(), let cb = queue.makeCommandBuffer() else { return }
        let e = m?.nextDrawable()
        draw(s, on: d.texture, mask: e?.texture, cb); cb.commit(); cb.waitUntilScheduled(); d.present(); e?.present()
    }

    private var spare: MTLTexture?      // 不要轮廓时画到这里，不存下来
    private func draw(_ strokes: [Stroke], on t: MTLTexture, mask m: MTLTexture?, _ cb: MTLCommandBuffer) {
        if m == nil, spare?.width != t.width || spare?.height != t.height {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: t.width, height: t.height, mipmapped: false); d.usage = .renderTarget; d.storageMode = device.supportsFamily(.apple7) ? .memoryless : .private
            spare = device.makeTexture(descriptor: d)
        }
        let p = MTLRenderPassDescriptor(), c = p.colorAttachments[0]!
        c.texture = t; c.loadAction = .clear; c.storeAction = .store; c.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        let k = p.colorAttachments[1]!; k.texture = m ?? spare; k.loadAction = .clear; k.storeAction = m == nil ? .dontCare : .store; k.clearColor = c.clearColor
        guard let e = cb.makeRenderCommandEncoder(descriptor: p) else { return }
        var view = SIMD2(Float(t.width), Float(t.height)); e.setVertexBytes(&view, length: MemoryLayout.size(ofValue: view), index: 2)
        func quad(_ given: Scene, _ limbs: [Limb], _ r: Relief) {
            var s = given; s.count = Int32(limbs.count); s.whole = r.whole ? 1 : 0; s.tile = r.tile
            e.setVertexBytes(&s, length: MemoryLayout<Scene>.stride, index: 0); e.setFragmentBytes(&s, length: MemoryLayout<Scene>.stride, index: 0)
            let placed = limbs.map { l -> Limb in
                var l = l; let m = l.inv.inverse, spare = l.wave.x + 0.07      // 摆开的幅度和厚度
                l.thin.x = r.thin[Int(l.slice)]; l.box = r.boxes[Int(l.slice)] + SIMD4(0, max(0, l.grow.z) / 2, spare, max(0, l.grow.z) / 2 + spare)
                let c = m * SIMD4(l.box.x, l.box.y, 0, 1), size = [m.columns.0, m.columns.1, m.columns.2].map(simd_length).max()!
                l.ball = SIMD4(c.x, c.y, c.z, (l.box.z * l.box.z + l.box.w * l.box.w).squareRoot() * size); return l
            }
            (placed.isEmpty ? [Limb()] : placed).withUnsafeBytes { e.setFragmentBytes($0.baseAddress!, length: $0.count, index: 1) }
            e.setFragmentTextures([r.base, r.ink, r.edge], range: 0..<3)
            e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        }
        for s in strokes {
            switch s {
            case .inlay(let s, let limbs, let r): e.setRenderPipelineState(inlay); quad(s, limbs, r)
            case .statue(let s, let limbs, let r): e.setRenderPipelineState(statue); quad(s, limbs, r)
            case .specks(let k):
                guard !k.isEmpty else { continue }
                e.setRenderPipelineState(speck)
                k.withUnsafeBytes { e.setVertexBytes($0.baseAddress!, length: min($0.count, 4080), index: 0) }
                e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: min(k.count, 85))
            }
        }
        e.endEncoding()
    }

    /// 画到图里，检查用
    func shot(_ s: [Stroke], _ w: Int, _ h: Int) -> CGImage {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false); d.usage = .renderTarget
        d.storageMode = device.supportsFamily(.apple7) ? .shared : .managed
        let t = device.makeTexture(descriptor: d)!, cb = queue.makeCommandBuffer()!
        draw(s, on: t, mask: nil, cb)
        if d.storageMode == .managed { let b = cb.makeBlitCommandEncoder()!; b.synchronize(resource: t); b.endEncoding() }
        cb.commit(); cb.waitUntilCompleted(); slowest = max(slowest, cb.gpuEndTime - cb.gpuStartTime)
        var px = [UInt8](repeating: 0, count: w*h*4); t.getBytes(&px, bytesPerRow: w*4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w*4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
                       provider: CGDataProvider(data: Data(px) as CFData)!, decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
    }
    private(set) var slowest = 0.0
}

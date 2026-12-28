import AppKit
import simd

/// 开发时的检查命令，把动作画成一张张静止的图来看
enum Check {
    static func run(_ args: [String]) -> Never {
        let rest = Array(args.dropFirst(2))
        switch args[1] {
        case "--check": let d = Dock(); d.attach(); print("辅助功能权限", AXIsProcessTrusted(), "Dock 监听", d.attached)
        case "--moves" where rest.count > 3: moves(rest[0], zoom: Int(rest[1])!, cols: Int(rest[2])!, Array(rest[3...]))
        case "--show" where rest.count > 4: show(rest[0], zoom: Double(rest[1])!, cols: Int(rest[2])!, at: rest[3].split(separator: ",").compactMap { Double($0) }, Array(rest[4...]))
        case "--curve": curve()
        case "--film" where !rest.isEmpty:
            app.setActivationPolicy(.accessory); let film = Film(rest[0]); film.run(); app.run()
        default: print("""
            --check                                      权限和 Dock 监听是否正常
            --moves 图 放大 每行几个 应用:状态…             图标里的动作：鼠标从左边进来停住，0.9 秒后往右划，2 秒后离开
            --show 图 放大 每行几个 时刻,… 应用:动作:道具,…:状态  完整表演：1 秒起跳，4.95 秒收场
                                                         状态是 alert、busy、sleep
            --curve                                      完整表演的动作有没有突变
            --film 视频                                   录演示视频
            """)
        }
        exit(0)
    }

    static func save(_ image: CGImage, _ path: String) { try! NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path)) }
    private static func board(_ w: Int, _ h: Int) -> CGContext {
        let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.setFillColor(CGColor(red: 0.62, green: 0.72, blue: 0.82, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: w, height: h)); return c
    }
    private static func art(_ path: String) -> (NSImage, Art) {
        let i = DockItem(element: AXUIElementCreateSystemWide(), title: "", subrole: path == "trash" ? "AXTrashDockItem" : "", url: path == "trash" ? nil : URL(fileURLWithPath: path), badge: nil), image = Look.image(i, Look.source(i))
        return (image, Art(image, Painter.shared!))
    }

    private static func mood(_ s: String) -> Mood { s == "alert" ? Mood(alerts: 4) : s == "busy" ? Mood(load: 1.2) : s == "sleep" ? Mood(asleep: true, dusty: true) : Mood() }

    private static func moves(_ out: String, zoom: Int, cols: Int, _ apps: [String]) {
        let px = 72, m = 92, s = m * zoom, shots = [2, 5, 8, 12, 16, 20, 26, 34, 50, 57, 62, 68, 100, 123, 128], w = s * (shots.count + 1), rows = (apps.count + cols - 1) / cols, ctx = board(w * cols, s * rows)
        for (i, a) in apps.enumerated() {
            let p = a.split(separator: ":").map(String.init), mood = mood(p.count > 1 ? p[1] : ""), t0 = Date(), (img, r) = art(p[0]), made = -t0.timeIntervalSinceNow * 1000, small = board(px, px)
            small.clear(CGRect(x: 0, y: 0, width: px, height: px)); small.interpolationQuality = .high
            small.draw(Sculptor.cgImage(Sculptor.bitmap(img)), in: CGRect(x: 0, y: 0, width: px, height: px)); let icon = small.makeImage()!
            ctx.interpolationQuality = zoom > 1 ? .none : .high
            let show = Show(Cast(r, kind: nil, props: [], asleep: false, dark: false, glass: false, Painter.shared!), mood: mood, news: min(mood.alerts, 2), side: 1, icon: CGRect(x: 5, y: 5, width: 36, height: 36), scale: 2, from: SIMD2(-0.45, 0.1))
            var still = 0
            func cell(_ k: Int, _ over: CGImage?) {
                let x = (i % cols) * w + k * s, y = (rows - 1 - i / cols) * s, d = (m - px) / 2 * zoom
                ctx.draw(icon, in: CGRect(x: x + d, y: y + d, width: px * zoom, height: px * zoom)); if let over { ctx.draw(over, in: CGRect(x: x, y: y, width: s, height: s)) }
            }
            cell(0, nil)
            for f in 1...180 {
                let x = 23 + 36 * (f < 54 ? -0.1 : min(0.4, -0.1 + Double(f - 54) * 0.04)); if f == 121 { show.leave() }
                let strokes = show.step(1/60, pointer: f > 120 ? nil : CGPoint(x: x, y: 27)); if show.phase != .done { still = f }
                if let k = shots.firstIndex(of: f) { cell(k + 1, Painter.shared!.shot(strokes, m, m)) }
            }
            print(i, URL(fileURLWithPath: p[0]).lastPathComponent, r.puppet.move.rawValue, r.puppet.whole ? "整块" : "", Int(made), "ms", String(format: "离开后 %.2f 秒收平", Double(still - 120) / 60))
        }
        print(String(format: "显卡最慢一帧 %.2f ms", Painter.shared!.slowest * 1000)); save(ctx.makeImage()!, out)
    }

    /// 卡片画成白块
    private static func show(_ out: String, zoom z: Double, cols: Int, at shots: [Double], _ list: [String]) {
        let W = 250, H = 300, rows = (shots.count + cols - 1) / cols, ctx = board(Int(Double(W * cols) * z), Int(Double(H * rows * list.count) * z)), floor: CGFloat = 132
        ctx.scaleBy(x: z, y: z)
        for (r, a) in list.enumerated() {
            let f = a.split(separator: ":", omittingEmptySubsequences: false).map(String.init), (img, art) = art(f[0]), mood = mood(f.count > 3 ? f[3] : ""), icon = CGRect(x: 107, y: 12, width: 36, height: 36)
            let cast = Cast(art, kind: f.count > 1 ? Kind(rawValue: f[1]) : nil, props: f.count > 2 ? f[2].split(separator: ",").map(String.init) : [], asleep: mood.asleep, dark: false, glass: false, Painter.shared!)
            let show = Show(cast, mood: mood, side: 1, icon: icon, scale: 2, from: SIMD2(-0.4, 0.1)), ground = Ground(peak: CGPoint(x: 125, y: floor + CGFloat(Show.size * (art.relief.rim - art.relief.foot)) - 1), floor: floor, span: 10...240)
            let still = Sculptor.cgImage(Sculptor.bitmap(img)); var frame = 0, n = 0, slow = 0.0
            while n < shots.count {
                frame += 1; let t = Double(frame) / 120, u = Date(), s = show.step(1/120, pointer: t < 4.95 ? CGPoint(x: 122, y: 28) : nil); slow = max(slow, -u.timeIntervalSinceNow)
                if frame == 84 { show.brace(true) }; if frame == 120 { show.launch(on: ground) }; if frame == 594 { show.leave() }
                if t < shots[n] { continue }
                ctx.saveGState(); ctx.translateBy(x: CGFloat(n % cols * W), y: CGFloat((list.count * rows - 1 - r * rows - n / cols) * H)); ctx.clip(to: CGRect(x: 0, y: 0, width: W - 2, height: H - 2))
                ctx.setFillColor(CGColor(gray: 1, alpha: 0.22)); ctx.fill(CGRect(x: 0, y: 5, width: W, height: 52)); ctx.draw(still, in: icon)
                if show.out { ctx.setFillColor(.white); ctx.addPath(CGPath(roundedRect: CGRect(x: 10, y: 56 - CGFloat(show.pose.press), width: 230, height: 76), cornerWidth: 18, cornerHeight: 18, transform: nil)); ctx.fillPath() }
                ctx.draw(Painter.shared!.shot(s, W * 2, H * 2), in: CGRect(x: 0, y: 0, width: W, height: H)); ctx.restoreGState(); n += 1
            }
            print(URL(fileURLWithPath: f[0]).lastPathComponent, art.puppet.move.rawValue, String(format: "算一帧最慢 %.1f ms，显卡最慢 %.2f ms", slow * 1000, Painter.shared!.slowest * 1000))
        }
        save(ctx.makeImage()!, out)
    }

    /// 每 1/240 秒取一次姿态，列出速度跳得最厉害的时刻
    private static func curve() {
        for k in ["plain", "windmill", "spout", "float", "burst", "grow", "steps", "clones", "beat", "swallow"] {
            let m = Motion(home: SIMD2(8, -160), homeSize: 0.31, kind: Kind(rawValue: k)!, mood: Mood(), side: 1), h = 1.0 / 240, names = ["x", "y", "大小", "宽", "高", "倾斜", "转身", "自转"]
            let P = (0...Int(3.6 / h)).map { i -> [Float] in let p = m.enter(min(Double(i) * h, Motion.entry)); return [p.at.x / 116, p.at.y / 116, p.size, p.wide, p.tall, p.lean, p.turn, p.wheel] }
            print(k, names.indices.compactMap { c in
                let jump = (1..<P.count-1).map { abs(P[$0+1][c] - 2 * P[$0][c] + P[$0-1][c]) / Float(h) }, i = jump.indices.max { jump[$0] < jump[$1] }!
                return jump[i] > 0.6 ? String(format: "%@ %.1f/s 在 %.3f", names[c], jump[i], Double(i + 1) * h) : nil
            }.joined(separator: "  "))
        }
    }
}

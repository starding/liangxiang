import AppKit
import simd

/// 系统的液态玻璃（macOS 26 起）
enum Glass {
    /// 用不用得上。要求减少透明度时，按没有玻璃的画法来
    static var on: Bool {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) { return !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency }
        #endif
        return false
    }

    static func card(_ intro: Intro, _ cast: Cast, dark: Bool) -> Stand {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *), cast.glass { return GlassCard(intro, cast, dark: dark) }
        #endif
        return Card(intro, dark: dark)
    }

    /// 垫在图形后面的一块，按图形的轮廓 mold 裁
    static func pane(_ mold: CALayer, dark: Bool) -> NSView? {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            let g = NSGlassEffectView(); g.cornerRadius = 0; g.appearance = Glass.look(dark); g.wantsLayer = true; g.layer!.mask = mold; return g
        }
        #endif
        return nil
    }

    /// 要定死：背后一暗，玻璃和旁边的字会自己翻成深色
    static func look(_ dark: Bool) -> NSAppearance? { NSAppearance(named: dark ? .darkAqua : .aqua) }
}

#if compiler(>=6.2)
/// 玻璃卡片。Dock 显示名字的气泡原地长大，铺成台子接住图形，收场时缩回去；道具是分出去的水滴。
/// 水滴离卡片近了会连在一起，由系统的玻璃容器来做
@available(macOS 26.0, *)
final class GlassCard: NSView, Stand {
    let size: CGSize
    private let small: CGSize       // 还是气泡的时候多大
    private let merge = NSGlassEffectContainerView(), bed = NSView(), plate = NSGlassEffectView(), drops: [NSGlassEffectView], sheet = NSView(), lines: [NSView]
    private var title = CGPoint.zero, rest = CGRect.zero, bubble = CGRect.zero, start = CGPoint.zero      // start：出场时图标在哪

    init(_ intro: Intro, _ cast: Cast, dark: Bool) {
        (lines, size) = Card.rows(intro, dark: dark); small = Act.label(intro.name)
        // 深色玻璃上，符号的颜色要提亮才看得清
        let hue = cast.art.accent, ink = hue == .systemGray ? NSColor.labelColor : dark ? hue.blended(withFraction: 0.45, of: .white) ?? hue : hue
        drops = cast.names.map { let g = NSGlassEffectView(); g.contentView = Skin(dark: dark, edge: 1, sign: Skin.sign($0, ink)); return g }
        super.init(frame: .zero)
        appearance = Glass.look(dark); wantsLayer = true
        plate.contentView = Skin(dark: dark, edge: 0.55)
        for g in [plate] + drops { bed.addSubview(g) }
        merge.spacing = 16; merge.contentView = bed; addSubview(merge)
        // 文字盖在玻璃上面。放在玻璃里，卡片停稳的那一刻系统会换一种画法，颜色会跳一下
        sheet.frame.size = size; for l in lines { sheet.addSubview(l) }; addSubview(sheet)
    }
    required init?(coder: NSCoder) { nil }

    func place(_ rest: CGRect, by icon: CGRect, side: CGFloat, in area: CGRect) {
        let b = CGRect(origin: Act.beside(icon, small, side), size: small)
        frame = area.union(rest).union(b).insetBy(dx: -8, dy: 0); merge.frame = bounds; bed.frame = bounds
        self.rest = rest.offsetBy(dx: -frame.minX, dy: -frame.minY); bubble = b.offsetBy(dx: -frame.minX, dy: -frame.minY); title = lines[0].frame.origin; start = icon.origin
    }

    private static func spring(_ t: Double, _ w: Double, _ z: Double) -> CGFloat {
        guard t > 0 else { return 0 }; let d = w * (1 - z*z).squareRoot(); return CGFloat(1 - exp(-z*w*t) * (cos(d*t) + z*w/d * sin(d*t)))
    }

    func pose(_ t: Double, gone: Double?, by icon: CGRect, press: CGFloat, drops d: [Drop]) {
        func mix(_ a: CGFloat, _ b: CGFloat, _ k: CGFloat) -> CGFloat { a + (b - a) * k }
        func ease(_ t: Double, _ a: Double, _ b: Double) -> CGFloat { CGFloat(Motion.ease(t, a, b)) }
        let off = gone.map { ease($0, 0, 0.24) } ?? 0, seen = ease(t, 0, 0.02) * (1 - (gone.map { ease($0, 0.17, 0.27) } ?? 0))      // 一出现就盖住 Dock 的气泡，慢了会看到两层字
        // 气泡先往上长，再往两边铺开；收场时缩回气泡大小，化掉。Dock 收起时气泡跟着图标走
        let b = bubble.offsetBy(dx: icon.minX - start.x, dy: icon.minY - start.y)
        let up = GlassCard.spring(t - 0.02, 16, 0.78) * (1 - off), out = GlassCard.spring(t - 0.04, 15, 0.74) * (1 - off)
        var lo = CGPoint(x: mix(b.minX, rest.minX, out), y: mix(b.minY, rest.minY, up)), hi = CGPoint(x: mix(b.maxX, rest.maxX, out), y: mix(b.maxY, rest.maxY, up))
        hi.y -= press; lo.y -= press * 0.25; lo.x -= press * 0.6; hi.x += press * 0.6        // 踩下去时往两边鼓
        plate.frame = CGRect(x: lo.x, y: lo.y, width: max(8, hi.x - lo.x), height: max(8, hi.y - lo.y))
        plate.cornerRadius = min(mix(small.height / 2, 22, min(1, up)), min(plate.frame.width, plate.frame.height) / 2); (plate.contentView as? Skin)?.fit(plate.frame.size, plate.cornerRadius)
        merge.alphaValue = seen; sheet.setFrameOrigin(CGPoint(x: plate.frame.midX - size.width / 2, y: plate.frame.maxY - size.height))
        for (i, l) in lines.enumerated() {      // 名字从气泡正中滑到标题的位置，其余的一行接一行显出来；收场时反过来
            if i > 0 { l.alphaValue = ease(t, 0.20 + 0.05 * Double(i), 0.40 + 0.05 * Double(i)) * (1 - (gone.map { ease($0, 0, 0.09) } ?? 0)); continue }
            let c = CGPoint(x: (size.width - l.frame.width) / 2, y: size.height - (plate.frame.height + l.frame.height) / 2)
            l.setFrameOrigin(CGPoint(x: mix(c.x, title.x, min(1.02, out)), y: mix(c.y, title.y, min(1, up)))); l.alphaValue = seen
        }
        let back = gone.map { ease($0, 0, 0.2) } ?? 0       // 收场时水滴流回正在缩小的卡片
        for (i, g) in drops.enumerated() {
            guard i < d.count, d[i].size > 1, back < 1 else { g.isHidden = true; continue }
            let s = CGFloat(d[i].size) * (1 - 0.5 * back); g.isHidden = false; g.cornerRadius = s / 2
            g.frame = CGRect(x: mix(CGFloat(d[i].at.x) - frame.minX, plate.frame.midX, back) - s/2, y: mix(CGFloat(d[i].at.y) - frame.minY, plate.frame.midY, back) - s/2, width: s, height: s)
            (g.contentView as? Skin)?.fit(g.frame.size, s / 2, seen: CGFloat(d[i].seen) * max(0, 1 - 2 * back))
        }
        merge.layoutSubtreeIfNeeded()
    }

    /// 玻璃里面的一层：底色，一圈上下亮、左右暗的细边；水滴中间还有个符号或几个字母
    private final class Skin: NSView {
        private let sign: NSView?, paint = CALayer(), rim = CAGradientLayer(), ring = CAShapeLayer()
        init(dark: Bool, edge: CGFloat, sign s: NSView? = nil) {
            sign = s; super.init(frame: .zero); wantsLayer = true
            // 系统的 tintColor 在不处于前台的窗口里只会让玻璃发灰，底色自己盖一层。深色的这一层在暗处不能再压暗，在亮处要压得住白字
            paint.backgroundColor = dark ? CGColor(gray: 0.2, alpha: 0.45) : CGColor(gray: 1, alpha: 0.4); layer!.addSublayer(paint)
            rim.colors = [0.85, 0.12, 0.10, 0.6].map { CGColor(gray: 1, alpha: $0 * edge) }; rim.locations = [0, 0.35, 0.65, 1]; rim.startPoint = CGPoint(x: 0.42, y: 1); rim.endPoint = CGPoint(x: 0.58, y: 0)
            ring.fillColor = nil; ring.strokeColor = .black; ring.lineWidth = 1; rim.mask = ring; layer!.addSublayer(rim)
            if let s { s.setFrameSize(s.fittingSize); addSubview(s) }
        }
        required init?(coder: NSCoder) { nil }
        static func sign(_ name: String, _ ink: NSColor) -> NSView {
            if let i = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 15, weight: .semibold)) { let v = NSImageView(image: i); v.contentTintColor = ink; return v }
            let v = NSTextField(labelWithString: name); v.font = .monospacedSystemFont(ofSize: name.count > 2 ? 11 : 14, weight: .bold); v.textColor = ink; return v
        }
        func fit(_ s: CGSize, _ r: CGFloat, seen: CGFloat = 1) {
            let b = CGRect(origin: .zero, size: s), k = max(0, min(r, s.width / 2, s.height / 2) - 0.5)      // 圆角比半边还大时，CGPath 会让程序崩溃
            paint.frame = b; paint.cornerRadius = r; rim.frame = b; ring.frame = b
            ring.path = CGPath(roundedRect: b.insetBy(dx: 0.5, dy: 0.5), cornerWidth: k, cornerHeight: k, transform: nil)
            sign?.alphaValue = seen; sign?.setFrameOrigin(CGPoint(x: (s.width - sign!.frame.width) / 2, y: (s.height - sign!.frame.height) / 2))
        }
    }
}
#endif

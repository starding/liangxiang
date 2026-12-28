import AppKit

/// 介绍卡片：图形站在上面的小台子。每一刻的样子都由 pose 算，和图形同一个时钟
protocol Stand: NSView {
    /// 铺开后多大
    var size: CGSize { get }
    /// rest：铺开后的位置；icon：从哪个图标长出来；side：Dock 在哪边，左 0 下 0.5 右 1；area：这一场用到的范围
    func place(_ rest: CGRect, by icon: CGRect, side: CGFloat, in area: CGRect)
    /// t：起跳后多久；gone：收场多久了；icon：图标此刻在哪；press：被图形踩下去多少
    func pose(_ t: Double, gone: Double?, by icon: CGRect, press: CGFloat, drops: [Drop])
}

/// 实心的卡片，系统没有液态玻璃时用
final class Card: NSView, Stand {
    let size: CGSize
    private let plate = CAGradientLayer(), haze = CALayer(), lines: [NSView]
    private var pivot = CGPoint.zero        // 从这一点长出来

    /// 几行文字，以及排好后要多大
    static func rows(_ intro: Intro, dark: Bool) -> ([NSView], CGSize) {
        let wide: CGFloat = 230
        func label(_ s: String, _ size: CGFloat, _ w: NSFont.Weight, _ c: NSColor) -> NSTextField {
            let l = NSTextField(wrappingLabelWithString: s); l.isSelectable = false; l.textColor = c
            l.font = size < 12 ? .monospacedDigitSystemFont(ofSize: size, weight: w) : .systemFont(ofSize: size, weight: w)
            l.stringValue = Card.fold(s, l.font!, wide - 4); l.setFrameSize(l.sizeThatFits(NSSize(width: wide, height: 1000))); return l     // 标签左右各留白 2
        }
        var rows: [NSView] = [label(intro.name, 15, .semibold, .labelColor)]
        if !intro.line.isEmpty { rows.append(label(intro.line, 13, .regular, .labelColor)) }
        if let s = intro.status {
            let t = label(s, 11, .regular, NSColor(white: dark ? 1 : 0, alpha: 0.62)), row = NSView(frame: NSRect(x: 0, y: 0, width: t.frame.width + 11, height: t.frame.height)), dot = CALayer()
            t.setFrameOrigin(NSPoint(x: 11, y: 0)); row.addSubview(t); row.wantsLayer = true
            dot.frame = CGRect(x: 2, y: t.frame.midY - 3, width: 6, height: 6); dot.cornerRadius = 3
            let c: NSColor = switch intro.tone { case .running: .systemGreen; case .alert: .systemOrange; case .idle: .systemGray }
            dot.backgroundColor = c.cgColor; row.layer!.addSublayer(dot)
            rows.append(row)
        }
        let gap: CGFloat = 5, w = max(150, (rows.map { $0.frame.width }.max()! + 28).rounded(.up)), h = (rows.reduce(0) { $0 + $1.frame.height } + gap * CGFloat(rows.count - 1) + 26).rounded(.up)
        var y = h - 13
        for r in rows { y -= r.frame.height; r.setFrameOrigin(NSPoint(x: 14, y: y.rounded())); y -= gap; r.wantsLayer = true }
        return (rows, CGSize(width: w, height: h))
    }

    init(_ intro: Intro, dark: Bool) {
        (lines, size) = Card.rows(intro, dark: dark)
        super.init(frame: NSRect(origin: .zero, size: size))
        wantsLayer = true; layer!.masksToBounds = false
        // 两层影子：远的一层虚，贴着的一层实
        for (l, blur, drop, a) in [(haze, 22.0, -9.0, 0.24), (plate, 2.5, -1.0, 0.14)] {
            l.frame = bounds; l.cornerRadius = 18; l.cornerCurve = .continuous
            l.shadowColor = .black; l.shadowRadius = blur; l.shadowOffset = CGSize(width: 0, height: drop); l.shadowOpacity = Float(dark ? a * 1.7 : a)
            l.shadowPath = CGPath(roundedRect: bounds, cornerWidth: 18, cornerHeight: 18, transform: nil)
            layer!.addSublayer(l)
        }
        // 光从上面来
        plate.colors = (dark ? [0.205, 0.165] : [1, 0.965]).map { CGColor(gray: $0, alpha: 1) }
        plate.startPoint = CGPoint(x: 0.5, y: 1); plate.endPoint = CGPoint(x: 0.5, y: 0)
        for l in lines { addSubview(l) }
        alphaValue = 0
    }
    required init?(coder: NSCoder) { nil }

    /// 一行放不下时，在最匀称的标点后面断开，不把词拆成两半
    static func fold(_ s: String, _ f: NSFont, _ limit: CGFloat) -> String {
        func width(_ t: Substring) -> CGFloat { (String(t).trimmingCharacters(in: .whitespaces) as NSString).size(withAttributes: [.font: f]).width }
        guard width(s[...]) > limit else { return s }
        let cuts = s.indices.dropLast().filter { "，。；：！？、,.;:!?".contains(s[$0]) && (s[$0].isASCII ? s[s.index(after: $0)] == " " : true) }.map { s.index(after: $0) }
        let best = cuts.map { (at: $0, wide: max(width(s[..<$0]), width(s[$0...]))) }.min { $0.wide < $1.wide }
        guard let b = best, b.wide <= limit else { return s }
        return s[..<b.at].trimmingCharacters(in: .whitespaces) + "\n" + s[b.at...].trimmingCharacters(in: .whitespaces)
    }

    func place(_ rest: CGRect, by icon: CGRect, side: CGFloat, in area: CGRect) {
        setFrameOrigin(rest.origin); pivot = CGPoint(x: min(max(icon.midX - rest.minX, 0), rest.width), y: min(max(icon.midY - rest.minY, 0), rest.height))
    }

    func pose(_ t: Double, gone: Double?, by icon: CGRect, press: CGFloat, drops: [Drop]) {
        let u = max(0, t - 0.05), e = Motion.ease, off = gone.map { CGFloat(e($0, 0, 0.16)) } ?? 0
        let k = 1 - 0.12 * CGFloat(exp(-13*u) * (cos(15*u) + 13/15 * sin(15*u))) - 0.05 * off      // 冒出来，略微过头再收住
        alphaValue = CGFloat(e(t, 0.05, 0.17)) * (1 - off)
        layer!.setAffineTransform(CGAffineTransform(a: k, b: 0, c: 0, d: k, tx: pivot.x * (1 - k), ty: pivot.y * (1 - k) - press))
        for (i, l) in lines.enumerated() {      // 一行接一行浮上来
            let a = CGFloat(e(t, 0.17 + 0.05 * Double(i), 0.38 + 0.05 * Double(i)))
            l.alphaValue = a; l.layer?.setAffineTransform(CGAffineTransform(translationX: 0, y: -6 * (1 - a)))
        }
    }
}

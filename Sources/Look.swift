import AppKit

/// 图标此刻在 Dock 里的样子。
/// 大多数就是文件图标。废纸篓有空有满，文件夹可以显示成里面的文件，带 NSDockTilePlugIn 的应用会自己换，系统仍然只给默认那张。
enum Look {
    enum Source: Equatable { case standard, file(URL), trash(full: Bool), unknown }

    /// 说不准它现在长什么样时，原位盖上去会换脸，所以平时不动
    static func known(_ item: DockItem) -> Bool { source(item) != .unknown }

    static func source(_ item: DockItem) -> Source {
        switch item.subrole {
        case "AXTrashDockItem": return .trash(full: dock("trash-full") as? Bool ?? true)
        case "AXFolderDockItem": return folded(item) ? .standard : .unknown
        case "AXDocumentDockItem": return .unknown      // 可能显示成内容的缩略图
        default: break
        }
        guard let u = item.url, let b = Bundle(url: u), let id = b.bundleIdentifier, b.infoDictionary?["NSDockTilePlugIn"] != nil else { return .standard }
        // 系统应用的插件大多只画角标，只有日历画今天的日期、时钟画此刻的时间
        if u.path.hasPrefix("/System/") { return ["com.apple.iCal", "com.apple.clock"].contains(id) ? .unknown : .standard }
        // 沙盒应用的设置在它自己的容器里，去读会弹授权，不碰
        if FileManager.default.fileExists(atPath: NSHomeDirectory() + "/Library/Containers/" + id) { return .unknown }
        CFPreferencesAppSynchronize(id as CFString)
        let keys = CFPreferencesCopyKeyList(id as CFString, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? [String] ?? []
        return pick(keys.filter { $0.localizedCaseInsensitiveContains("icon") }.sorted().map { ($0, CFPreferencesCopyAppValue($0 as CFString, id as CFString)) }) {
            b.url(forResource: $0, withExtension: nil) ?? b.url(forResource: $0, withExtension: "png") ?? b.url(forResource: $0, withExtension: "icns")
        }
    }

    private static func dock(_ key: String) -> Any? { let id = "com.apple.dock" as CFString; CFPreferencesAppSynchronize(id); return CFPreferencesCopyAppValue(key as CFString, id) }
    /// 文件夹是显示成文件夹，还是显示成里面的一叠文件（默认）
    private static func folded(_ item: DockItem) -> Bool {
        (dock("persistent-others") as? [[String: Any]] ?? []).contains { t in
            guard let d = t["tile-data"] as? [String: Any], d["displayas"] as? Int == 1, let s = (d["file-data"] as? [String: Any])?["_CFURLString"] as? String else { return false }
            return URL(string: s)?.standardizedFileURL.path == item.url?.standardizedFileURL.path
        }
    }

    /// 名字带 icon 的设置里：指向包内唯一一张图就用它；全是空的说明没换过；其他情况说不准
    static func pick(_ values: [(String, Any?)], find: (String) -> URL?) -> Source {
        var files = Set<URL>(), other = false
        for (_, v) in values {
            if let s = v as? String {
                if s.isEmpty { continue }
                if let f = find(s), ["png", "icns", "jpg", "jpeg", "tiff"].contains(f.pathExtension.lowercased()) { files.insert(f) } else { other = true }
            } else if let d = v as? Data { if !d.isEmpty, d != Data("null".utf8) { other = true } }
            else if v is NSNumber || v == nil { continue }
            else { other = true }
        }
        if files.count == 1 { return .file(files.first!) }
        return files.isEmpty && !other ? .standard : .unknown
    }

    static func image(_ item: DockItem, _ s: Source) -> NSImage {
        if case .trash(let full) = s { return NSImage(named: full ? NSImage.trashFullName : NSImage.trashEmptyName)! }
        if case .file(let u) = s, let i = NSImage(contentsOf: u) { return fitted(i) }
        let i = NSWorkspace.shared.icon(forFile: item.url?.path ?? "/"), v = try? item.url?.resourceValues(forKeys: [.isUserImmutableKey, .isSystemImmutableKey])
        return v?.isUserImmutable == true || v?.isSystemImmutable == true ? unlocked(i) : i
    }

    /// 上了锁的应用，图标左下角贴着一把小锁。它不是图形，拿右下角翻过来补上再拆；Dock 画的那把离图形远，不会被盖住
    private static func unlocked(_ i: NSImage) -> NSImage {
        NSImage(size: NSSize(width: 512, height: 512), flipped: false) { r in
            i.draw(in: r); let c = CGRect(x: 0, y: 0, width: r.width * 0.28, height: r.height * 0.28)
            guard let g = NSGraphicsContext.current?.cgContext else { return false }
            g.clear(c); g.clip(to: c); g.translateBy(x: r.width, y: 0); g.scaleBy(x: -1, y: 1); i.draw(in: r); return true
        }
    }

    /// 包里的原图留白不一，Dock 会缩放到和其他图标一样大（底板占 824/1024）
    private static func fitted(_ i: NSImage) -> NSImage {
        let n = Sculptor.n, px = Sculptor.bitmap(i)
        var x0 = n, x1 = -1, y0 = n, y1 = -1
        for y in 0..<n { for x in 0..<n where px[(y*n + x)*4 + 3] > 200 { x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y) } }
        let w = CGFloat(max(x1 - x0, y1 - y0) + 1) / CGFloat(n)
        guard w > 0.6, w < 0.97 else { return i }
        let k = 824 / 1024 / w, cx = CGFloat(x0 + x1 + 1) / 2 / CGFloat(n), cy = 1 - CGFloat(y0 + y1 + 1) / 2 / CGFloat(n)
        return NSImage(size: NSSize(width: 512, height: 512), flipped: false) { r in
            let s = r.width * k
            i.draw(in: NSRect(x: r.midX - cx * s, y: r.midY - cy * s, width: s, height: s)); return true
        }
    }
}

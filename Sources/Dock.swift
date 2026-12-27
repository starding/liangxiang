import AppKit
import ApplicationServices

struct DockItem {
    let element: AXUIElement
    let title: String
    let subrole: String
    let url: URL?
    let badge: String?
    var fixedFrame: CGRect? = nil   // 仅供 --play 预览
    var frame: CGRect { fixedFrame ?? Dock.frame(element) }
}

final class Dock {
    static func value(_ e: AXUIElement, _ key: String) -> AnyObject? {
        var v: AnyObject?
        return AXUIElementCopyAttributeValue(e, key as CFString, &v) == .success ? v : nil
    }
    /// 转成 AppKit 坐标（原点在主屏左下角）
    static func frame(_ e: AXUIElement) -> CGRect {
        guard let v = value(e, "AXFrame") else { return .zero }
        var r = CGRect.zero
        AXValueGetValue(v as! AXValue, .cgRect, &r)
        r.origin.y = (NSScreen.screens.first?.frame.height ?? 0) - r.maxY
        return r
    }
    static func item(_ e: AXUIElement) -> DockItem {
        DockItem(element: e, title: value(e, "AXTitle") as? String ?? "", subrole: value(e, "AXSubrole") as? String ?? "",
                 url: value(e, "AXURL") as? URL, badge: value(e, "AXStatusLabel") as? String)
    }

    var onHover: ((DockItem?) -> Void)?
    private var pid: pid_t = 0
    private var list: AXUIElement?
    private var observer: AXObserver?

    var attached: Bool { observer != nil }

    /// 可重复调用：刚拿到授权、Dock 重启、或 Dock 换了一份图标列表时重新接上。
    /// 只比进程号不够：Dock 刚启动时给出的列表随后会被换掉，继续听旧的就再也收不到通知。
    func attach() {
        guard AXIsProcessTrusted(), let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else { return }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        guard let l = (Dock.value(root, "AXChildren") as? [AXUIElement])?.first(where: { Dock.value($0, "AXRole") as? String == "AXList" }) else { return }
        if app.processIdentifier == pid, observer != nil, let list, CFEqual(list, l) { return }
        if let o = observer { CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(o), .commonModes); observer = nil }
        var o: AXObserver?
        let cb: AXObserverCallback = { _, _, _, ref in Unmanaged<Dock>.fromOpaque(ref!).takeUnretainedValue().changed() }
        guard AXObserverCreate(app.processIdentifier, cb, &o) == .success, let o,
              AXObserverAddNotification(o, l, kAXSelectedChildrenChangedNotification as CFString, Unmanaged.passUnretained(self).toOpaque()) == .success
        else { return }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(o), .commonModes)
        pid = app.processIdentifier; list = l; observer = o
    }

    var frame: CGRect { list.map(Dock.frame) ?? .zero }

    /// 每个应用当前的角标数字
    func badges() -> [String: Int] {
        guard let list, let kids = Dock.value(list, "AXChildren") as? [AXUIElement] else { return [:] }
        var out = [String: Int]()
        for e in kids where Dock.value(e, "AXSubrole") as? String == "AXApplicationDockItem" {
            if let u = Dock.value(e, "AXURL") as? URL, let id = Bundle(url: u)?.bundleIdentifier { out[id] = Int(Dock.value(e, "AXStatusLabel") as? String ?? "") ?? 0 }
        }
        return out
    }

    func selected() -> DockItem? {
        guard let list, let e = (Dock.value(list, "AXSelectedChildren") as? [AXUIElement])?.first else { return nil }
        return Dock.item(e)
    }
    private func changed() { onHover?(selected()) }
}

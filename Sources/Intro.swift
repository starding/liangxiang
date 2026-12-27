import AppKit

struct Intro {
    enum Tone { case running, idle, alert }
    let name: String
    let line: String
    let status: String?
    let tone: Tone
    var mood = Mood()
}

/// 动作要表达的真实状态
struct Mood {
    var asleep = false      // 应用没有运行
    var dusty = false       // 两周以上没打开
    var alerts = 0          // 待处理条数
    var days = 0            // 多少天没打开
    var load: Double = 0    // 占用的 CPU，1 = 一个核心跑满
}

/// 值得探头说一句的新情况。同一件事只说一次。
enum News {
    private static let store = UserDefaults.standard
    private static func get(_ k: String, _ id: String) -> Double { (store.dictionary(forKey: k)?[id] as? Double) ?? 0 }
    private static func set(_ k: String, _ id: String, _ v: Double) {
        var d = store.dictionary(forKey: k) ?? [:]; d[id] = v; store.set(d, forKey: k)
    }

    static func take(_ id: String, _ m: Mood) -> (text: String, tone: Intro.Tone)? {
        let now = Date().timeIntervalSince1970
        if m.alerts > 0, Double(m.alerts) > get("seenAlerts", id) {
            set("seenAlerts", id, Double(m.alerts))
            return (T("\(m.alerts) 条待处理", "\(m.alerts) waiting"), .alert)
        }
        if m.load >= 1, now - get("saidBusy", id) > 4 * 3600 {     // 占满一个核心以上；四小时内不重复
            set("saidBusy", id, now)
            return ("CPU \(Int(m.load * 100))%", .alert)
        }
        if m.dusty {
            let opened = floor(now / 86400) - Double(m.days)       // 上次打开的那天，误差一天内算同一次
            if abs(opened - get("saidDusty", id)) > 1 {
                set("saidDusty", id, opened)
                return (T("\(m.days / 7) 周没见了", "\(m.days / 7) weeks, long time no see"), .idle)
            }
        }
        return nil
    }
    /// 消息读掉后把记录降下来，之后再来新的才会重新提醒
    static func settle(_ counts: [String: Int]) {
        var d = store.dictionary(forKey: "seenAlerts") ?? [:], changed = false
        for (id, v) in d { if let old = v as? Double, let n = counts[id], Double(n) < old { d[id] = Double(n); changed = true } }
        if changed { store.set(d, forKey: "seenAlerts") }
    }
}

enum Intros {
    static let userFile = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Liangxiang/\(Language.file).json")
    static var builtin: URL? { Bundle.main.url(forResource: Language.file, withExtension: "json") }

    static func load(_ url: URL?) -> [String: String] {
        guard let url, let d = try? Data(contentsOf: url) else { return [:] }
        return (try? JSONDecoder().decode([String: String].self, from: d)) ?? [:]
    }
    static func ensureUserFile() {
        let fm = FileManager.default
        guard !fm.fileExists(atPath: userFile.path), let builtin else { return }
        try? fm.createDirectory(at: userFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? fm.copyItem(at: builtin, to: userFile)
    }

    /// 应用包内所有进程（含辅助进程）的 CPU 之和
    static func load(of app: URL) -> Double {
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: "/bin/ps"); p.arguments = ["-axo", "%cpu=,comm="]
        p.standardOutput = pipe; p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return 0 }
        let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self), prefix = app.path + "/"
        return text.split(separator: "\n").reduce(0) { sum, l in
            let f = l.drop { $0 == " " }.split(separator: " ", maxSplits: 1)
            guard f.count == 2, f[1].drop(while: { $0 == " " }).hasPrefix(prefix) else { return sum }
            return sum + (Double(f[0]) ?? 0) / 100
        }
    }

    static func act(_ item: DockItem) -> (kind: Kind?, props: [String]) {
        let key = item.subrole == "AXTrashDockItem" ? "trash" : item.url.flatMap { Bundle(url: $0)?.bundleIdentifier } ?? "folder"
        let mine = userFile.deletingLastPathComponent().appendingPathComponent("acts.json")
        let line = load(mine)[key] ?? load(Bundle.main.url(forResource: "acts", withExtension: "json"))[key] ?? ""
        let w = line.split(separator: " ").map(String.init)
        return (w.first.flatMap(Kind.init), Array(w.dropFirst().prefix(3)))
    }

    static let categories: [String: String] = Language.zh ? ["developer-tools": "开发工具", "productivity": "效率工具", "business": "商务办公应用", "finance": "财务应用",
        "education": "教育应用", "utilities": "实用工具", "social-networking": "社交应用", "music": "音乐应用", "video": "视频应用",
        "photography": "摄影应用", "graphics-design": "设计工具", "entertainment": "娱乐应用", "news": "新闻应用", "games": "游戏",
        "reference": "参考资料应用", "lifestyle": "生活应用", "travel": "旅行应用", "weather": "天气应用", "medical": "医疗应用",
        "healthcare-fitness": "健康应用", "sports": "体育应用"]
        : ["developer-tools": "A developer tool", "productivity": "A productivity app", "business": "A business app", "finance": "A finance app",
        "education": "An education app", "utilities": "A utility", "social-networking": "A social app", "music": "A music app", "video": "A video app",
        "photography": "A photography app", "graphics-design": "A design tool", "entertainment": "An entertainment app", "news": "A news app", "games": "A game",
        "reference": "A reference app", "lifestyle": "A lifestyle app", "travel": "A travel app", "weather": "A weather app", "medical": "A medical app",
        "healthcare-fitness": "A health app", "sports": "A sports app"]

    static func duration(_ s: TimeInterval) -> String {
        let m = Int(s / 60)
        if m < 1 { return T("刚刚启动", "Just launched") }
        if m < 60 { return T("已运行 \(m) 分钟", "Up \(m) min") }
        if m < 1440 { return T("已运行 \(m/60) 小时", "Up \(m/60) hr") + (m % 60 > 0 ? T(" \(m%60) 分钟", " \(m%60) min") : "") }
        return T("已运行 \(m/1440) 天", "Up \(m/1440) " + (m < 2880 ? "day" : "days"))
    }

    static func make(_ item: DockItem) -> Intro {
        let user = load(userFile), base = load(builtin)
        func text(_ k: String) -> String? { user[k] ?? base[k] }
        if item.subrole == "AXTrashDockItem" { return Intro(name: item.title, line: text("trash") ?? "", status: nil, tone: .idle) }
        guard let url = item.url, let bundle = Bundle(url: url), let id = bundle.bundleIdentifier else {
            return Intro(name: item.title, line: text("folder") ?? "", status: nil, tone: .idle)
        }
        let info = bundle.infoDictionary ?? [:]
        let line: String
        if let t = text(id) { line = t }
        else if let s = info["CrAppModeShortcutURL"] as? String, let h = URL(string: s)?.host { line = T("\(h) 的网页应用", "Web app for \(h)") }
        else if let c = (info["LSApplicationCategoryType"] as? String)?.replacingOccurrences(of: "public.app-category.", with: ""), let n = categories[c] { line = n }
        else if let v = info["CFBundleShortVersionString"] as? String { line = T("版本 \(v)", "Version \(v)") }
        else { line = id }

        var mood = Mood()
        mood.alerts = max(0, Int(item.badge ?? "") ?? 0)
        let app = NSRunningApplication.runningApplications(withBundleIdentifier: id).first { $0.bundleURL?.standardizedFileURL == url.standardizedFileURL }
        if let app {
            mood.load = load(of: url)
            let cpu = mood.load >= 0.05 ? " · CPU \(Int(mood.load * 100))%" : ""
            if mood.alerts > 0 { return Intro(name: item.title, line: line, status: T("\(mood.alerts) 条待处理", "\(mood.alerts) waiting for you") + cpu, tone: .alert, mood: mood) }
            return Intro(name: item.title, line: line, status: (app.launchDate.map { duration(-$0.timeIntervalSinceNow) } ?? T("运行中", "Running")) + cpu, tone: .running, mood: mood)
        }
        mood.asleep = true
        var status = T("未运行", "Not running")
        if let md = MDItemCreateWithURL(nil, url as CFURL), let d = MDItemCopyAttribute(md, kMDItemLastUsedDate) as? Date {
            let f = RelativeDateTimeFormatter(); f.locale = Locale(identifier: T("zh_CN", "en_US"))
            status = T("上次打开：", "Last opened ") + f.localizedString(for: d, relativeTo: Date())
            mood.days = Int(-d.timeIntervalSinceNow / 86400)
            mood.dusty = mood.days >= 14
        }
        return Intro(name: item.title, line: line, status: status, tone: .idle, mood: mood)
    }
}

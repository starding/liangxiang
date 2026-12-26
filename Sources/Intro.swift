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
    var load: Double = 0    // 占用的 CPU，1 = 一个核心跑满
}

enum Intros {
    static let userFile = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Liangxiang/intros.json")
    static var builtin: URL? { Bundle.main.url(forResource: "intros", withExtension: "json") }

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

    static let categories = ["developer-tools": "开发工具", "productivity": "效率工具", "business": "商务办公应用", "finance": "财务应用",
        "education": "教育应用", "utilities": "实用工具", "social-networking": "社交应用", "music": "音乐应用", "video": "视频应用",
        "photography": "摄影应用", "graphics-design": "设计工具", "entertainment": "娱乐应用", "news": "新闻应用", "games": "游戏",
        "reference": "参考资料应用", "lifestyle": "生活应用", "travel": "旅行应用", "weather": "天气应用", "medical": "医疗应用",
        "healthcare-fitness": "健康应用", "sports": "体育应用"]

    static func duration(_ s: TimeInterval) -> String {
        let m = Int(s / 60)
        if m < 1 { return "刚刚启动" }
        if m < 60 { return "已运行 \(m) 分钟" }
        if m < 1440 { return "已运行 \(m/60) 小时" + (m % 60 > 0 ? " \(m%60) 分钟" : "") }
        return "已运行 \(m/1440) 天"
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
        else if let s = info["CrAppModeShortcutURL"] as? String, let h = URL(string: s)?.host { line = "\(h) 的网页应用" }
        else if let c = (info["LSApplicationCategoryType"] as? String)?.replacingOccurrences(of: "public.app-category.", with: ""), let n = categories[c] { line = n }
        else if let v = info["CFBundleShortVersionString"] as? String { line = "版本 \(v)" }
        else { line = id }

        var mood = Mood()
        mood.alerts = max(0, Int(item.badge ?? "") ?? 0)
        let app = NSRunningApplication.runningApplications(withBundleIdentifier: id).first { $0.bundleURL?.standardizedFileURL == url.standardizedFileURL }
        if let app {
            mood.load = load(of: url)
            let cpu = mood.load >= 0.05 ? " · CPU \(Int(mood.load * 100))%" : ""
            if mood.alerts > 0 { return Intro(name: item.title, line: line, status: "\(mood.alerts) 条待处理" + cpu, tone: .alert, mood: mood) }
            return Intro(name: item.title, line: line, status: (app.launchDate.map { duration(-$0.timeIntervalSinceNow) } ?? "运行中") + cpu, tone: .running, mood: mood)
        }
        mood.asleep = true
        var status = "未运行"
        if let md = MDItemCreateWithURL(nil, url as CFURL), let d = MDItemCopyAttribute(md, kMDItemLastUsedDate) as? Date {
            let f = RelativeDateTimeFormatter(); f.locale = Locale(identifier: "zh_CN")
            status = "上次打开：" + f.localizedString(for: d, relativeTo: Date())
            mood.dusty = -d.timeIntervalSinceNow > 14 * 86400
        }
        return Intro(name: item.title, line: line, status: status, tone: .idle, mood: mood)
    }
}

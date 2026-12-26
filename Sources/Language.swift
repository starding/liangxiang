import Foundation

enum Language {
    /// 首选语言是中文就用中文，否则用英文。可在系统设置里为本应用单独指定。
    static let zh = (UserDefaults.standard.stringArray(forKey: "AppleLanguages")?.first ?? Locale.preferredLanguages.first ?? "en").hasPrefix("zh")
    static let file = zh ? "intros" : "intros.en"
}
func T(_ zh: String, _ en: String) -> String { Language.zh ? zh : en }

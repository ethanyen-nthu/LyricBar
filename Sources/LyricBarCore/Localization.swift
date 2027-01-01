// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Foundation

/// The languages LyricBar's own interface can be shown in. English text in the
/// source is the key; everything else is looked up in a table.
public enum UILanguage: String, CaseIterable, Codable, Sendable, Identifiable {
    case system
    case english
    case traditionalChinese
    case simplifiedChinese
    case japanese
    case korean

    public var id: String { rawValue }

    /// How a language names itself, so people can find theirs in any language.
    /// `system` has no name of its own; the picker words it.
    public var nativeName: String? {
        switch self {
        case .system: return nil
        case .english: return "English"
        case .traditionalChinese: return "繁體中文"
        case .simplifiedChinese: return "简体中文"
        case .japanese: return "日本語"
        case .korean: return "한국어"
        }
    }

    /// Turns a choice into a language that is actually shown. `system` follows the
    /// first language in the system's list that LyricBar has; anything else is English.
    public static func resolve(_ choice: UILanguage, preferred: [String] = Locale.preferredLanguages) -> UILanguage {
        if choice != .system { return choice }
        for entry in preferred {
            let code = entry.lowercased()
            if code.hasPrefix("zh") {
                let traditional = code.contains("hant")
                    || code.hasSuffix("-tw") || code.hasSuffix("-hk") || code.hasSuffix("-mo")
                return traditional ? .traditionalChinese : .simplifiedChinese
            }
            if code.hasPrefix("ja") { return .japanese }
            if code.hasPrefix("ko") { return .korean }
            if code.hasPrefix("en") { return .english }
        }
        return .english
    }
}

/// Looks up the interface text for the language in use. Safe to call from anywhere.
public final class Translator: @unchecked Sendable {
    public static let shared = Translator()

    private let lock = NSLock()
    private var language: UILanguage = .english
    private var simplifiedCache: [String: String] = [:]
    private lazy var text = InterfaceText(Self.source() ?? "")

    /// Where the contents of `Resources/strings.tsv` come from. Asked once, when a text is first wanted in another language.
    public static var source: () -> String? = { nil }

    public init() {}

    public func setLanguage(_ language: UILanguage) {
        lock.lock()
        defer { lock.unlock() }
        self.language = language == .system ? UILanguage.resolve(.system) : language
    }

    /// The text for `english` in the language in use, or the English itself when the
    /// language is English or there is no translation yet.
    public func tr(_ english: String) -> String {
        lock.lock()
        defer { lock.unlock() }
        switch language {
        case .system, .english:
            return english
        case .traditionalChinese:
            return text.chinese[english] ?? english
        case .simplifiedChinese:
            if let cached = simplifiedCache[english] { return cached }
            guard let traditional = text.chinese[english] else { return english }
            let converted = Self.toSimplified(traditional)
            simplifiedCache[english] = converted
            return converted
        case .japanese:
            return text.japanese[english] ?? english
        case .korean:
            return text.korean[english] ?? english
        }
    }

    /// Simplified Chinese is the Traditional text converted character by character,
    /// then the words that differ between Taiwan and the mainland are swapped.
    public static func toSimplified(_ traditional: String) -> String {
        var text = ChineseScript.convert(traditional, .toSimplified)
        for (taiwan, mainland) in simplifiedWordFixes {
            text = text.replacingOccurrences(of: taiwan, with: mainland)
        }
        return text
    }

    /// Written in the converted (simplified) spelling of the Taiwanese word. Longer
    /// entries come first so that they win over the shorter ones inside them.
    static let simplifiedWordFixes: [(String, String)] = [
        ("选单列", "菜单栏"),
        ("顶部列", "顶部栏"),
        ("版面配置", "布局"),
        ("自订", "自定义"),
        ("共用", "共享"),
        ("结束 LyricBar", "退出 LyricBar"),
        ("应用程式", "应用程序"),
        ("内距", "内边距"),
        ("缩到最小", "最小化"),
        ("资料夹", "文件夹"),
        ("快速键", "快捷键"),
        ("剪贴簿", "剪贴板"),
        ("软体", "软件"),
        ("设定", "设置"),
        ("档案", "文件"),
        ("滑鼠", "鼠标"),
        ("程式", "程序"),
        ("预设", "默认"),
        ("网路", "网络"),
        ("荧幕", "屏幕"),
        ("浏海", "刘海"),
        ("专案", "项目"),
        ("其他资料", "其他数据"),
        ("回报问题", "反馈问题"),
        ("选单", "菜单"),
        ("字型", "字体"),
        ("伺服器", "服务器"),
        ("连线", "连接"),
        ("讯息", "消息"),
        ("资讯", "信息"),
        ("视窗", "窗口"),
        ("按一下", "点按"),
        ("使用者", "用户"),
        ("储存", "保存"),
        ("连结", "链接"),
        ("登入", "登录"),
        ("支援", "支持"),
        ("相容", "兼容"),
        ("影像", "图像"),
        ("记忆体", "内存"),
        ("存取", "访问"),
        ("快取", "缓存"),
        ("桌布", "壁纸"),
        ("游标", "指针"),
        ("拖曳", "拖动"),
        ("版面", "布局"),
        ("图示", "图标"),
        ("贴上", "粘贴"),
        ("剪下", "剪切"),
        ("还原", "撤销"),
    ]
}

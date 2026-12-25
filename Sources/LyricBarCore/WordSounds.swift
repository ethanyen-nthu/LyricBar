// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import Foundation
import NaturalLanguage

/// Roughly how a word of a lyric sounds, in the speech sounds `WordNet` listens for.
///
/// Rough is enough: the words are known, and only where they are sung has to be found. On ten songs in four languages these
/// letter rules placed 89% of the words within 0.3 seconds, a full pronunciation dictionary 91%.
public enum WordSounds {
    static let names = [
        "a", "aɪ", "aʊ", "b", "d", "dʒ", "e", "ee", "eɪ", "eː", "f", "h", "i", "iː", "j", "k", "l", "m", "n", "o", "oʊ", "oː", "p", "r",
        "s", "ss", "t", "ts", "tʃ", "tː", "u", "uː", "v", "w", "x", "y", "z", "æ", "ç", "ð", "ŋ", "ɐ", "ɑː", "ɑːɹ", "ɑ̃", "ɔ", "ɔː", "ɔ̃",
        "ə", "ɚ", "ɛ", "ɛ̃", "ɜ", "ɜː", "ɡ", "ɣ", "ɪ", "ɲ", "ɹ", "ɾ", "ʁ", "ʃ", "ʊ", "ʊɹ", "ʌ", "ʒ", "ʝ", "β", "θ", " ",
    ]
    static let gap = 69
    static let nothing = 71
    /// "Oh", "ah" and "eh" are sung with whatever vowel comes: each stands for any of these. They are numbered after the
    /// network's own sounds, and are as likely as the likeliest of theirs.
    static let cries: [(name: String, vowels: [Int])] = [
        ("~o", ["oʊ", "o", "oː", "u", "uː", "ɔ", "ɔː", "ɔ̃", "ʊ", "ʌ", "ə", "aʊ"]),
        ("~a", ["a", "aɪ", "aʊ", "æ", "ɐ", "ɑː", "ɑ̃", "ʌ", "ə", "ɔ", "ɔː", "ɛ", "ɑːɹ"]),
        ("~e", ["e", "eɪ", "eː", "ɛ", "ɛ̃", "æ", "ə", "ɪ", "ɜ", "ɜː"]),
    ].map { row in (row.0, row.1.compactMap { names.firstIndex(of: $0) }) }
    private static let places = Dictionary(uniqueKeysWithValues: names.enumerated().map { ($0.element, $0.offset) }
        + cries.enumerated().map { ($0.element.name, WordNet.sounds + $0.offset) })

    static func number(_ name: String) -> Int? { places[name] }

    /// The sounds of every piece of every line, as `LineProgress.tokens` cuts it. A piece without any (a comma) has none.
    public static func sounds(of lines: [String], lexicon: Lexicon? = nil) -> [[[Int]]] {
        let tongue = Tongue(of: lines)
        return lines.map { line in
            let tokens = LineProgress.tokens(line)
            if tongue == .japanese, let read = japanese(line, tokens, lexicon) { return read }
            var pieces = tokens.map { sounds(of: $0, tongue, lexicon) }
            // Every Korean syllable is a piece, but how it sounds depends on the ones it is written together with.
            var run: [Int] = []
            func join() {
                if run.count > 1 {
                    for (i, said) in zip(run, koreanSyllables(run.compactMap { tokens[$0].precomposedStringWithCanonicalMapping.unicodeScalars.first })) { pieces[i] = numbers(said) }
                }
                run = []
            }
            for (i, token) in tokens.enumerated() {
                let said = token.precomposedStringWithCanonicalMapping.unicodeScalars.filter { $0 != " " }
                guard said.count == 1, let one = said.first, (0xAC00...0xD7A3).contains(one.value) else { join(); continue }
                run.append(i)
                if token.hasSuffix(" ") { join() }
            }
            join()
            return pieces
        }
    }

    /// How many seconds later than it is sung the network hears a word of each line. It learned from European languages; on
    /// singers recorded alone and mixed with other music, Chinese came 0.07 s late, Japanese and Korean 0.05.
    public static func lateness(of lines: [String]) -> [Double] {
        func has(_ line: String, _ ranges: ClosedRange<UInt32>...) -> Bool { line.unicodeScalars.contains { c in ranges.contains { $0.contains(c.value) } } }
        let isJapanese = lines.contains { has($0, 0x3041...0x30FA) }
        return lines.map { line in
            if has(line, 0xAC00...0xD7A3, 0x3041...0x30FA) { return 0.045 }
            guard has(line, 0x3400...0x9FFF) else { return 0 }
            return isJapanese ? 0.045 : 0.065
        }
    }

    /// Common words that the letter rules get wrong, with their sounds: English, French, German and Spanish
    /// (`Resources/words.sounds`, made by `scripts/word-model/lexicon.py`).
    public struct Lexicon: Sendable {
        private let words: [String: [String: [Int]]]

        public init(text: String) {
            var words: [String: [String: [Int]]] = [:]
            var tongue = ""
            var rows: [String: [Int]] = [:]
            for line in text.split(separator: "\n") {
                if line.first == "#" {
                    words[tongue] = rows
                    tongue = String(line.dropFirst())
                    rows = [:]
                } else if let space = line.lastIndex(of: " ") {
                    rows[String(line[..<space])] = line[line.index(after: space)...].utf8.map { Int($0) - 40 }.filter { (0..<71).contains($0) }
                }
            }
            words[tongue] = rows
            self.words = words
        }

        func sounds(of word: String, _ tongue: Tongue) -> [String]? {
            let code: String
            switch tongue {
            case .english, .chinese, .japanese, .korean: code = "en"
            case .french: code = "fr"
            case .german: code = "de"
            case .spanish: code = "es"
            case .other: return nil
            }
            return words[code]?[word]?.map { WordSounds.names[$0] }
        }
    }

    enum Tongue {
        case english, french, german, spanish, chinese, japanese, korean, other

        init(of lines: [String]) {
            var kana = 0, han = 0, hangul = 0, latin = 0
            for scalar in lines.joined().unicodeScalars where scalar.properties.isAlphabetic {
                switch scalar.value {
                case 0x3040...0x30FF: kana += 1
                case 0x3400...0x9FFF: han += 1
                case 0xAC00...0xD7AF: hangul += 1
                case 0..<0x250: latin += 1
                default: break
                }
            }
            if hangul > 20, hangul * 3 > latin { self = .korean; return }
            if kana > 20, kana * 6 > han { self = .japanese; return }
            if han > 20, han * 6 > latin { self = .chinese; return }
            let recognizer = NLLanguageRecognizer()
            recognizer.processString(lines.prefix(60).joined(separator: "\n"))
            switch recognizer.dominantLanguage {
            case .english?: self = .english
            case .french?: self = .french
            case .german?: self = .german
            case .spanish?: self = .spanish
            default: self = .other
            }
        }
    }

    static func sounds(of token: String, _ tongue: Tongue, _ lexicon: Lexicon? = nil) -> [Int] {
        var out: [String] = []
        var word = "", hangul: [Unicode.Scalar] = []
        func flush() {
            if !word.isEmpty { out += latin(word, tongue, lexicon) }
            if !hangul.isEmpty { out += korean(hangul) }
            word = ""
            hangul = []
        }
        for scalar in token.precomposedStringWithCanonicalMapping.unicodeScalars {
            switch scalar.value {
            case 0xAC00...0xD7A3:
                if !word.isEmpty { flush() }
                hangul.append(scalar)
            case 0x3400...0x9FFF: flush(); out += pinyin(String(scalar))
            case 0x3040...0x30FF: flush(); out += romaji(String(scalar))
            case 0x30, 0x31...0x39: flush(); out += digits[Int(scalar.value) - 0x30].split(separator: ".").map(String.init)
            case 0x27, 0x2019: if hangul.isEmpty { word += "'" }
            default:
                if !hangul.isEmpty { flush() }
                if scalar.value < 0x250 { if scalar.properties.isAlphabetic { word.unicodeScalars.append(scalar) } } else if scalar.properties.isAlphabetic {
                    // Greek, Cyrillic, Arabic, Thai: read by how they are written in Latin letters.
                    word += String(scalar).applyingTransform(.toLatin, reverse: false) ?? ""
                }
            }
        }
        flush()
        return numbers(out)
    }

    /// As numbers, without the same one twice in a row, which could not be told apart when sung.
    private static func numbers(_ list: [String]) -> [Int] {
        var out: [Int] = []
        for name in list { if let n = places[name], out.last != n { out.append(n) } }
        return out
    }

    private static let digits = ["z.ɪ.ɹ.oʊ", "w.ʌ.n", "t.uː", "θ.ɹ.iː", "f.ɔː.ɹ", "f.aɪ.v", "s.ɪ.k.s", "s.ɛ.v.ə.n", "eɪ.t", "n.aɪ.n"]

    // MARK: Latin letters

    private static let common: [String: [String]] = {
        let text = """
        the=ð.ə you=j.uː your=j.ʊɹ of=ʌ.v one=w.ʌ.n once=w.ʌ.n.s was=w.ʌ.z were=w.ɜː are=ɑːɹ do=d.uː does=d.ʌ.z done=d.ʌ.n to=t.uː too=t.uː two=t.uː who=h.uː
        what=w.ʌ.t where=w.ɛ.ɹ there=ð.ɛ.ɹ their=ð.ɛ.ɹ they've=ð.eɪ.v i'm=aɪ.m i'll=aɪ.l i've=aɪ.v don't=d.oʊ.n.t can't=k.æ.n.t won't=w.oʊ.n.t said=s.ɛ.d
        says=s.ɛ.z have=h.æ.v love=l.ʌ.v come=k.ʌ.m some=s.ʌ.m from=f.ɹ.ʌ.m gonna=ɡ.ə.n.ə wanna=w.ɔ.n.ə could=k.ʊ.d would=w.ʊ.d should=ʃ.ʊ.d through=θ.ɹ.uː
        though=ð.oʊ enough=ɪ.n.ʌ.f only=oʊ.n.l.i every=ɛ.v.ɹ.i people=p.iː.p.ə.l away=ɐ.w.eɪ again=ɐ.ɡ.ɛ.n heart=h.ɑːɹ.t know=n.oʊ now=n.aʊ how=h.aʊ our=aʊ.ɚ
        hour=aʊ.ɚ eyes=aɪ.z eye=aɪ world=w.ɜː.l.d word=w.ɜː.d work=w.ɜː.k baby=b.eɪ.b.i tonight=t.ə.n.aɪ.t because=b.ɪ.k.ʌ.z been=b.ɪ.n being=b.iː.ɪ.ŋ
        into=ɪ.n.t.ʊ want=w.ɔ.n.t down=d.aʊ.n never=n.ɛ.v.ɚ ever=ɛ.v.ɚ over=oʊ.v.ɚ other=ʌ.ð.ɚ another=ɐ.n.ʌ.ð.ɚ mother=m.ʌ.ð.ɚ brother=b.ɹ.ʌ.ð.ɚ
        nothing=n.ʌ.θ.ɪ.ŋ something=s.ʌ.m.θ.ɪ.ŋ everything=ɛ.v.ɹ.ɪ.θ.ɪ.ŋ someone=s.ʌ.m.w.ʌ.n everyone=ɛ.v.ɹ.ɪ.w.ʌ.n tomorrow=t.ə.m.ɑː.ɹ.oʊ
        yesterday=j.ɛ.s.t.ɚ.d.eɪ beautiful=b.j.uː.ɾ.i.f.ə.l friend=f.ɹ.ɛ.n.d friends=f.ɹ.ɛ.n.d.z blood=b.l.ʌ.d door=d.ɔː.ɹ floor=f.l.ɔː.ɹ give=ɡ.ɪ.v
        lives=l.ɪ.v.z move=m.uː.v lose=l.uː.z gone=ɡ.ɔ.n alone=ɐ.l.oʊ.n 'cause=k.ɔː.z cause=k.ɔː.z ain't=eɪ.n.t hold=h.oʊ.l.d told=t.oʊ.l.d cold=k.oʊ.l.d
        soul=s.oʊ.l so=s.oʊ go=ɡ.oʊ no=n.oʊ my=m.aɪ by=b.aɪ why=w.aɪ try=t.ɹ.aɪ cry=k.ɹ.aɪ fly=f.l.aɪ sky=s.k.aɪ time=t.aɪ.m life=l.aɪ.f like=l.aɪ.k
        mind=m.aɪ.n.d find=f.aɪ.n.d behind=b.h.aɪ.n.d inside=ɪ.n.s.aɪ.d die=d.aɪ lie=l.aɪ fire=f.aɪ.ɚ desire=d.ɪ.z.aɪ.ɚ yeah=j.ɛ.h oh=oʊ ooh=uː ah=ɑː la=l.æ
        na=n.ɑː hey=h.eɪ we=w.iː me=m.iː he=h.iː she=ʃ.iː be=b.iː i=aɪ a=ɐ live=l.ɪ.v
        """
        var out: [String: [String]] = [:]
        for entry in text.split(whereSeparator: \.isWhitespace) {
            let parts = entry.split(separator: "=")
            if parts.count == 2 { out[String(parts[0])] = parts[1].split(separator: ".").map(String.init) }
        }
        return out
    }()

    private typealias Rules = (groups: [(String, [String])], letters: [Character: String])

    private static func letters(_ changes: [Character: String]) -> [Character: String] {
        let base: [Character: String] = [
            "a": "a", "b": "b", "c": "k", "d": "d", "e": "e", "f": "f", "g": "ɡ", "h": "h", "i": "i", "j": "ʒ", "k": "k", "l": "l", "m": "m",
            "n": "n", "o": "o", "p": "p", "q": "k", "r": "ɾ", "s": "s", "t": "t", "u": "u", "v": "v", "w": "w", "y": "i", "z": "z",
        ]
        return base.merging(changes) { $1 }
    }

    private static let english: Rules = ([
        ("tion", ["ʃ", "ə", "n"]), ("igh", ["aɪ"]), ("th", ["θ"]), ("sh", ["ʃ"]), ("ch", ["tʃ"]), ("ph", ["f"]), ("wh", ["w"]), ("ck", ["k"]),
        ("ng", ["ŋ"]), ("qu", ["k", "w"]), ("ee", ["iː"]), ("ea", ["iː"]), ("oo", ["uː"]), ("ou", ["aʊ"]), ("ow", ["oʊ"]), ("ai", ["eɪ"]),
        ("ay", ["eɪ"]), ("oa", ["oʊ"]), ("oi", ["ɔ", "ɪ"]), ("oy", ["ɔ", "ɪ"]), ("er", ["ɚ"]), ("ar", ["ɑːɹ"]), ("or", ["ɔː", "ɹ"]),
        ("ir", ["ɜː"]), ("ur", ["ɜː"]),
    ], letters(["a": "æ", "e": "ɛ", "i": "ɪ", "j": "dʒ", "o": "ɑː", "r": "ɹ", "u": "ʌ"]))
    private static let french: Rules = ([
        ("eau", ["o"]), ("ou", ["u"]), ("oi", ["w", "a"]), ("ai", ["ɛ"]), ("au", ["o"]), ("eu", ["ə"]), ("on", ["ɔ̃"]), ("an", ["ɑ̃"]),
        ("en", ["ɑ̃"]), ("in", ["ɛ̃"]), ("ch", ["ʃ"]), ("qu", ["k"]), ("gn", ["ɲ"]), ("ph", ["f"]), ("é", ["e"]), ("è", ["ɛ"]), ("ê", ["ɛ"]), ("ç", ["s"]),
    ], letters(["e": "ə", "r": "ʁ", "u": "y"]))
    private static let german: Rules = ([
        ("sch", ["ʃ"]), ("ch", ["ç"]), ("ei", ["aɪ"]), ("ie", ["iː"]), ("eu", ["ɔ"]), ("äu", ["ɔ"]), ("au", ["aʊ"]), ("ß", ["s"]), ("ü", ["y"]),
        ("ö", ["ə"]), ("ä", ["ɛ"]), ("z", ["ts"]), ("w", ["v"]), ("v", ["f"]), ("ng", ["ŋ"]),
    ], letters(["j": "j"]))
    private static let spanish: Rules = ([
        ("ch", ["tʃ"]), ("ll", ["ʝ"]), ("qu", ["k"]), ("ñ", ["ɲ"]), ("rr", ["r"]), ("j", ["x"]), ("v", ["β"]), ("z", ["θ"]), ("h", []),
    ], letters([:]))
    private static let other: Rules = ([
        ("sh", ["ʃ"]), ("ch", ["tʃ"]), ("ts", ["ts"]), ("ny", ["ɲ"]), ("ng", ["ŋ"]), ("qu", ["k"]), ("š", ["ʃ"]), ("č", ["tʃ"]), ("ž", ["ʒ"]), ("ş", ["ʃ"]), ("ç", ["tʃ"]),
    ], letters(["j": "j", "y": "j"]))

    /// The vowels of a word that is only a cry: "oh", "aah", "uooo", "aha". Nil for any other.
    static func cry(_ word: String) -> [String]? {
        let plain = word.folding(options: .diacriticInsensitive, locale: nil).filter(\.isLetter)
        guard plain.count >= 2, let first = plain.first, "aeou".contains(first), plain.allSatisfy({ "aeiouhw".contains($0) }),
              plain.contains("h") || ["oo", "aa", "uu", "uo"].contains(where: plain.contains) || plain.hasSuffix("aw") else { return nil }
        return plain.split(separator: "h").map { "ou".contains($0.first ?? "a") ? "~o" : $0.first == "a" ? "~a" : "~e" }
    }

    static func latin(_ word: String, _ tongue: Tongue, _ lexicon: Lexicon? = nil) -> [String] {
        var text = word.lowercased()
        if let cry = cry(text) { return cry }
        if let known = lexicon?.sounds(of: text, tongue) { return known }
        // English words turn up in songs of every language, but only a song in Chinese, Japanese or Korean means them by Latin letters.
        let rules: Rules
        switch tongue {
        case .french: rules = french
        case .german: rules = german
        case .spanish: rules = spanish
        case .other: rules = other
        case .english, .chinese, .japanese, .korean:
            if let known = common[text] { return known }
            rules = english
            if text.count > 3, text.hasSuffix("e") { text.removeLast() }
        }
        if tongue == .french {
            for end in ["ent", "es", "e", "s", "t", "x", "d"] where text.hasSuffix(end) && text.count > end.count {
                text.removeLast(end.count)
                break
            }
        }
        var out: [String] = []
        var rest = Substring(text)
        scan: while let first = rest.first {
            for (group, sound) in rules.groups where rest.hasPrefix(group) {
                out += sound
                rest = rest.dropFirst(group.count)
                continue scan
            }
            rest = rest.dropFirst()
            if let sound = rules.letters[first] {
                out.append(sound)
            } else if let plain = String(first).folding(options: .diacriticInsensitive, locale: nil).first, let sound = rules.letters[plain] {
                out.append(sound)
            }
        }
        return out.isEmpty && text.contains(where: \.isLetter) ? ["ə"] : out
    }

    // MARK: Chinese

    private static let firsts: [(String, String)] = [
        ("zh", "dʒ"), ("ch", "tʃ"), ("sh", "ʃ"), ("b", "b"), ("p", "p"), ("m", "m"), ("f", "f"), ("d", "d"), ("t", "t"), ("n", "n"), ("l", "l"),
        ("g", "ɡ"), ("k", "k"), ("h", "h"), ("j", "dʒ"), ("q", "tʃ"), ("x", "ʃ"), ("r", "ɹ"), ("z", "ts"), ("c", "ts"), ("s", "s"), ("y", "j"), ("w", "w"),
    ]
    private static let finals: [String: [String]] = [
        "a": ["a"], "o": ["ɔ"], "e": ["ə"], "i": ["i"], "u": ["u"], "v": ["y"], "ai": ["aɪ"], "ei": ["eɪ"], "ao": ["aʊ"], "ou": ["oʊ"], "an": ["a", "n"],
        "en": ["ə", "n"], "ang": ["ɑː", "ŋ"], "eng": ["ə", "ŋ"], "ong": ["ʊ", "ŋ"], "er": ["ɑːɹ"], "in": ["i", "n"], "ing": ["i", "ŋ"],
    ]

    /// A character by its usual Mandarin reading.
    static func pinyin(_ character: String) -> [String] {
        guard let read = character.applyingTransform(.mandarinToLatin, reverse: false) else { return ["ə"] }
        let marked = read.decomposedStringWithCanonicalMapping.replacingOccurrences(of: "u\u{308}", with: "v")
        return syllable(String(marked.unicodeScalars.filter { $0.isASCII && $0.properties.isAlphabetic }).lowercased())
    }

    /// One syllable of pinyin without its tone ("ü" as "v").
    static func syllable(_ text: String) -> [String] {
        var rest = text, first = ""
        var out: [String] = []
        if let found = firsts.first(where: { text.hasPrefix($0.0) }) {
            first = found.0
            out = [found.1]
            rest = String(text.dropFirst(first.count))
        }
        if rest == "i", ["zh", "ch", "sh", "r", "z", "c", "s"].contains(first) { return out + ["ə"] }
        if rest.hasPrefix("u"), ["j", "q", "x", "y"].contains(first) { rest = "v" + rest.dropFirst() }
        if first == "y", rest.hasPrefix("i") || rest.hasPrefix("v") { out = [] }
        if first == "w", rest == "u" { out = [] }
        let marks = Array(rest)
        if marks.count > 1 {
            if marks[0] == "i", "aoeu".contains(marks[1]) {
                out.append("j")
                rest = rest == "iu" ? "ou" : String(rest.dropFirst())
            } else if marks[0] == "u", "aoein".contains(marks[1]) {
                out.append("w")
                rest = rest == "ui" ? "ei" : rest == "un" ? "en" : String(rest.dropFirst())
            } else if marks[0] == "v", "aen".contains(marks[1]) {
                out.append("y")
                rest = rest == "vn" ? "en" : String(rest.dropFirst())
            }
        }
        if rest == "e", out.last == "j" || out.last == "y" { return out + ["ɛ"] }
        if rest == "an", out.last == "j" { return out + ["ɛ", "n"] }
        return out + (finals[rest] ?? ["ə"])
    }

    // MARK: Korean

    private static let koreanFirsts = ["ɡ", "k", "n", "d", "t", "ɾ", "m", "b", "p", "s", "s", "", "dʒ", "tʃ", "tʃ", "k", "t", "p", "h"]
    private static let koreanMiddles = [
        "a", "ɛ", "j a", "j ɛ", "ʌ", "e", "j ʌ", "j e", "o", "w a", "w ɛ", "w e", "j o", "u", "w ʌ", "w e", "w i", "j u", "ʊ", "ʊ i", "i",
    ]
    private static let koreanLasts = [
        "", "k", "k", "k", "n", "n", "n", "t", "l", "k", "m", "l", "l", "l", "p", "l", "m", "p", "p", "t", "t", "ŋ", "t", "t", "k", "t", "p", "t",
    ]

    /// A last consonant as it sounds when the next syllable starts with a vowel: what stays, and what moves over.
    private static let koreanLinks = [
        "", "ɡ", "k", "ɡ s", "n", "n dʒ", "n", "d", "ɾ", "l ɡ", "l m", "l b", "l s", "l t", "l p", "ɾ", "m", "b", "b s", "s", "s", "ŋ", "dʒ", "tʃ", "k", "t", "p", "",
    ]

    /// Syllables written together, as they are said together.
    static func korean(_ scalars: [Unicode.Scalar]) -> [String] { koreanSyllables(scalars).flatMap { $0 } }

    /// The same for each syllable. All of `scalars` have to be Korean syllables.
    private static func koreanSyllables(_ scalars: [Unicode.Scalar]) -> [[String]] {
        let places = scalars.map { min(max(Int($0.value) - 0xAC00, 0), 11_171) }
        var all: [[String]] = [], moved: String?
        for (i, place) in places.enumerated() {
            var out: [String] = []
            defer { all.append(out) }
            let first = moved ?? koreanFirsts[place / 588]
            moved = nil
            if !first.isEmpty { out.append(first) }
            out += koreanMiddles[place % 588 / 28].split(separator: " ").map(String.init)
            let last = place % 28
            guard last > 0 else { continue }
            let next = i + 1 < places.count ? koreanFirsts[places[i + 1] / 588] : nil
            // ㅇ stays where it is.
            if next == "", last != 21 {
                var link = koreanLinks[last].split(separator: " ").map(String.init)
                moved = link.popLast()
                out += link
                continue
            }
            var sound = koreanLasts[last]
            switch (next, sound) {
            case ("n", "k"), ("m", "k"), ("ɾ", "k"): sound = "ŋ"
            case ("n", "t"), ("m", "t"), ("ɾ", "t"): sound = "n"
            case ("n", "p"), ("m", "p"), ("ɾ", "p"): sound = "m"
            case ("h", "k"), ("h", "t"), ("h", "p"): continue
            default: break
            }
            out.append(sound)
        }
        return all
    }

    // MARK: Japanese

    /// Kana, or how a word is read, in the Latin letters used for it.
    static func romaji(_ text: String) -> [String] {
        let read = (text.applyingTransform(.toLatin, reverse: false) ?? "").folding(options: .diacriticInsensitive, locale: nil).lowercased()
        let groups: [(String, [String])] = [
            ("shi", ["ʃ", "i"]), ("chi", ["tʃ", "i"]), ("tsu", ["ts", "u"]), ("sh", ["ʃ"]), ("ch", ["tʃ"]), ("ts", ["ts"]), ("fu", ["f", "u"]), ("j", ["dʒ"]), ("y", ["j"]),
        ]
        let table = letters([:])
        var out: [String] = []
        var rest = Substring(read.filter { $0.isASCII && $0.isLetter })
        scan: while let first = rest.first {
            for (group, sound) in groups where rest.hasPrefix(group) {
                out += sound
                rest = rest.dropFirst(group.count)
                continue scan
            }
            rest = rest.dropFirst()
            if let sound = table[first] { out.append(sound) }
        }
        return out
    }

    /// A line with Chinese characters read the Japanese way, which depends on the words they stand in. The sounds of a
    /// word are dealt out evenly over the characters that have no reading of their own.
    private static func japanese(_ line: String, _ tokens: [String], _ lexicon: Lexicon?) -> [[Int]]? {
        guard line.unicodeScalars.contains(where: { (0x3400...0x9FFF).contains($0.value) }) else { return nil }
        let text = line as NSString
        // Where each piece starts in the line; `tokens` leaves out nothing but doubled spaces.
        var places: [Int] = []
        var at = 0
        for token in tokens {
            let word = token.trimmingCharacters(in: .whitespaces)
            let found = text.range(of: word, options: .literal, range: NSRange(location: at, length: text.length - at))
            guard found.location != NSNotFound else { return nil }
            places.append(found.location)
            at = found.location + found.length
        }
        var out = [[Int]](repeating: [], count: tokens.count)
        var done = [Bool](repeating: false, count: tokens.count)
        let tokenizer = CFStringTokenizerCreate(nil, text, CFRange(location: 0, length: text.length), kCFStringTokenizerUnitWord, Locale(identifier: "ja") as CFLocale)
        while CFStringTokenizerAdvanceToNextToken(tokenizer) != [] {
            let range = CFStringTokenizerGetCurrentTokenRange(tokenizer)
            let inside = places.indices.filter { places[$0] >= range.location && places[$0] < range.location + range.length }
            guard !inside.isEmpty, inside.contains(where: { tokens[$0].unicodeScalars.contains { (0x3400...0x9FFF).contains($0.value) } }),
                  let read = CFStringTokenizerCopyCurrentTokenAttribute(tokenizer, kCFStringTokenizerAttributeLatinTranscription) as? String else { continue }
            let all = Self.numbers(romaji(read))
            guard all.count >= inside.count else { continue }
            for (n, i) in inside.enumerated() {
                out[i] = Array(all[(n * all.count / inside.count)..<((n + 1) * all.count / inside.count)])
                done[i] = true
            }
        }
        for i in tokens.indices where !done[i] { out[i] = sounds(of: tokens[i], .japanese, lexicon) }
        return out
    }
}

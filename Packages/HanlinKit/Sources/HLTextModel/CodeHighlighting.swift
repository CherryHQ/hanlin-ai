import Foundation

/// Lexical highlighting for fenced code. Token ranges use TextKit's UTF-16 offsets.
public enum CodeTokenKind: Sendable { case comment, string, keyword, number }

public struct CodeToken: Sendable, Equatable {
    public let range: NSRange
    public let kind: CodeTokenKind
}

private struct CodeGrammar: Sendable {
    let pattern: NSRegularExpression
    let keywords: Set<String>
    let ignoresCase: Bool

    init(_ words: String, lineComment: String?, blockComment: String? = nil,
         string: String = CodeGrammar.quoted, ignoresCase: Bool = false) {
        let comments = [lineComment, blockComment].compactMap { $0 }.joined(separator: "|")
        let number = #"\b(?:0[xX][0-9a-fA-F_]+|0[bB][01_]+|[0-9][0-9_]*(?:\.[0-9_]+)?(?:[eE][+-]?[0-9_]+)?)\b"#
        // Each alternative has one capture so a single regex pass assigns disjoint spans.
        let expression = "(" + (comments.isEmpty ? "(?!)" : comments) + ")|(" + string + ")|(" + number + ")|([\\p{L}_$][\\p{L}\\p{N}_$]*)"
        pattern = try! NSRegularExpression(pattern: expression)
        keywords = Set(words.split(separator: " ").map(String.init))
        self.ignoresCase = ignoresCase
    }

    static let quoted = #""(?:\\[\s\S]|[^"\\\n])*(?:"|\\?(?=\n|\z))|'(?:\\[\s\S]|[^'\\\n])*(?:'|\\?(?=\n|\z))"#
    static let cBlock = #"/\*[\s\S]*?(?:\*/|\z)"#
    static let triple = #"["]{3}[\s\S]*?(?:["]{3}|\z)|'''[\s\S]*?(?:'''|\z)"#
    static let backtick = #"`(?:\\[\s\S]|[^`\\])*(?:`|\\?\z)"#

    static let languages: [String: Self] = {
        let slash = #"//[^\n]*"#, hash = #"[#][^\n]*"#
        let common = "if else for while return break continue switch case default do"
        var result: [String: Self] = [:]
        func add(_ aliases: String, _ words: String, _ line: String?, _ block: String? = nil,
                 _ strings: String = quoted, folded: Bool = false) {
            let grammar = Self(words, lineComment: line, blockComment: block, string: strings, ignoresCase: folded)
            for name in aliases.split(separator: " ") { result[String(name)] = grammar }
        }
        add("swift", common + " let var func enum struct class import actor async await throws try catch guard in nil true false protocol extension public private static self some init", slash, cBlock, triple + "|" + quoted)
        add("python py", "def class import from as if elif else while for in async await yield return True False None match case try except finally raise pass with and or not lambda global nonlocal break continue", hash, nil, triple + "|" + quoted)
        let js = common + " var let const function async await export import from class extends new throw try catch finally of in this null undefined true false typeof instanceof yield"
        add("javascript js jsx mjs cjs", js, slash, cBlock, backtick + "|" + quoted)
        add("typescript ts tsx", js + " type interface implements namespace declare keyof readonly public private number string boolean unknown never as", slash, cBlock, backtick + "|" + quoted)
        let c = common + " auto char int long short float double void const static struct union enum typedef sizeof unsigned signed volatile extern"
        add("c h", c, slash, cBlock)
        add("cpp c++ cxx hpp", c + " class namespace template typename public private protected virtual using constexpr nullptr true false new delete try catch throw", slash, cBlock)
        add("csharp cs c#", common + " using namespace class public private static void int string bool var new async await foreach in interface override null true false try catch throw", slash, cBlock)
        add("java", common + " package import class interface record public private protected static void int boolean new extends implements throws throw try catch finally null true false", slash, cBlock)
        add("kotlin kt kts", common + " fun val var when in is class object package import suspend override interface data sealed null true false", slash, cBlock, triple + "|" + quoted)
        add("go golang", common + " package import func type struct interface range map chan select defer go nil true false const var", slash, cBlock, backtick + "|" + quoted)
        add("rust rs", common + " fn let mut impl trait pub use mod enum struct match loop move async await where self Self true false unsafe crate dyn", slash, cBlock)
        add("ruby rb", "def end class module if elsif else unless while until do begin rescue ensure return yield require true false nil self attr_reader", hash)
        add("php", common + " function echo namespace class new public private protected static use throw try catch null true false foreach as", #"(?://|[#])[^\n]*"#, cBlock)
        add("bash sh shell zsh", "if then elif else fi for in do done while until case esac function local export readonly return break continue", hash)
        add("sql", "select from where insert into update delete join inner left right on group by having order asc desc limit offset distinct as and or not null true false create table alter drop values with union all case when then else end", #"--[^\n]*"#, cBlock, #"'(?:''|[^'])*(?:'|\z)|"(?:""|[^"])*(?:"|\z)"#, folded: true)
        add("json", "true false null", nil, nil, #""(?:\\[\s\S]|[^"\\\n])*(?:"|\\?(?=\n|\z))"#)
        add("jsonc", "true false null", slash, cBlock)
        add("yaml yml", "true false null yes no", hash, nil, quoted, folded: true)
        add("toml", "true false", hash, nil, triple + "|" + quoted)
        add("lua", "local function end if then elseif else for in do while repeat until return nil true false and or not break", #"--(?!\[\[)[^\n]*"#, #"--\[\[[\s\S]*?(?:\]\]|\z)"#)
        add("r", "function if else for while repeat in next break return TRUE FALSE NULL NA Inf NaN", hash)
        add("dart", common + " void final const var class new import abstract mixin async await null true false late required extends implements", slash, cBlock, triple + "|" + quoted)
        return result
    }()
}

public struct CodeHighlightBuffer {
    public struct Patch {
        public let range: NSRange
        public let tokens: [CodeToken]
    }

    private var source = ""
    private var previousLanguage: String?
    private var restart = 0
    public init() {}

    public mutating func update(_ text: String, language: String?) -> Patch {
        let key = language?.lowercased()
        let start = key == previousLanguage && text.utf8.starts(with: source.utf8) ? restart : 0
        let nsText = text as NSString
        let range = NSRange(location: start, length: nsText.length - start)
        var tokens: [CodeToken] = []
        let newline = nsText.range(of: "\n", options: .backwards, range: range)
        var nextStart = newline.location == NSNotFound ? start : NSMaxRange(newline)
        if let key, let grammar = CodeGrammar.languages[key] {
            grammar.pattern.enumerateMatches(in: text, options: [.withTransparentBounds], range: range) { match, _, _ in
                guard let match else { return }
                let kind: CodeTokenKind
                if match.range(at: 1).location != NSNotFound { kind = .comment }
                else if match.range(at: 2).location != NSNotFound { kind = .string }
                else if match.range(at: 3).location != NSNotFound { kind = .number }
                else {
                    let word = nsText.substring(with: match.range)
                    guard grammar.keywords.contains(grammar.ignoresCase ? word.lowercased() : word) else { return }
                    kind = .keyword
                }
                tokens.append(CodeToken(range: match.range, kind: kind))
                if match.range.location < nextStart, NSMaxRange(match.range) >= nextStart {
                    nextStart = match.range.location
                }
            }
        }
        source = text
        previousLanguage = key
        restart = nextStart
        return Patch(range: range, tokens: tokens)
    }
}

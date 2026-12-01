import Foundation

/// Abstract syntax tree for the KaTeX-compatible TeX math subset.
public indirect enum MathNode: Equatable, Sendable {
    case row([MathNode])
    case symbol(String, kind: SymbolKind)
    case text(String, style: TextStyle)
    case fraction(numerator: MathNode, denominator: MathNode)
    case sqrt(index: MathNode?, radicand: MathNode)
    case scripts(base: MathNode, sub: MathNode?, sup: MathNode?)
    case largeOp(symbol: String, sub: MathNode?, sup: MathNode?)
    case delimited(left: String, body: MathNode, right: String)
    case matrix(kind: MatrixKind, rows: [[MathNode]])
    case accent(kind: AccentKind, body: MathNode)
    case space(CGFloat)

    public enum SymbolKind: Equatable, Sendable {
        case ordinary
        case variable
        case number
        case binaryOp
        case relation
        case punctuation
    }

    public enum TextStyle: Equatable, Sendable {
        case roman
        case bold
        case italic
        case blackboard
        case calligraphic
        case monospace
    }

    public enum MatrixKind: String, Equatable, Sendable {
        case plain = "matrix"
        case paren = "pmatrix"
        case bracket = "bmatrix"
        case brace = "Bmatrix"
        case pipe = "vmatrix"
        case doublePipe = "Vmatrix"
        case cases = "cases"
        case aligned = "aligned"
    }

    public enum AccentKind: Equatable, Sendable {
        case hat, bar, overline, underline, vec, tilde, dot, ddot, overbrace, underbrace
    }
}

/// Parses a TeX math expression (with or without outer `$`/`$$`/`\(...\)`/`\[...\]` delimiters) into a `MathNode`.
public enum MathParser {
    public struct ParseError: Error, Equatable, LocalizedError {
        public let message: String
        public var errorDescription: String? { message }
    }

    private enum Token: Equatable {
        case command(String)
        case text(Character)
        case openBrace
        case closeBrace
        case openBracket
        case closeBracket
        case caret
        case underscore
        case ampersand
        case newline
        case whitespace
    }

    public static func stripDelimiters(_ input: String) -> (tex: String, isDisplay: Bool) {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("$$") && trimmed.hasSuffix("$$") && trimmed.count >= 4 {
            return (String(trimmed.dropFirst(2).dropLast(2)).trimmingCharacters(in: .whitespacesAndNewlines), true)
        }
        if trimmed.hasPrefix("\\[") && trimmed.hasSuffix("\\]") && trimmed.count >= 4 {
            return (String(trimmed.dropFirst(2).dropLast(2)).trimmingCharacters(in: .whitespacesAndNewlines), true)
        }
        if trimmed.hasPrefix("\\(") && trimmed.hasSuffix("\\)") && trimmed.count >= 4 {
            return (String(trimmed.dropFirst(2).dropLast(2)).trimmingCharacters(in: .whitespacesAndNewlines), false)
        }
        if trimmed.hasPrefix("$") && trimmed.hasSuffix("$") && trimmed.count >= 2 {
            return (String(trimmed.dropFirst(1).dropLast(1)).trimmingCharacters(in: .whitespacesAndNewlines), false)
        }
        return (trimmed, false)
    }

    public static func parse(_ input: String) throws -> MathNode {
        let (tex, _) = stripDelimiters(input)
        let tokens = tokenize(tex)
        var parser = Cursor(tokens: tokens)
        let node = try parser.parseSequence(stopAt: { _ in false })
        return node
    }

    private static func tokenize(_ source: String) -> [Token] {
        var tokens: [Token] = []
        let chars = Array(source)
        var i = 0
        while i < chars.count {
            let ch = chars[i]
            switch ch {
            case "\\":
                i += 1
                guard i < chars.count else { break }
                let next = chars[i]
                if next == "\\" {
                    tokens.append(.newline)
                    i += 1
                } else if next.isLetter {
                    var name = ""
                    while i < chars.count && chars[i].isLetter {
                        name.append(chars[i])
                        i += 1
                    }
                    tokens.append(.command(name))
                } else {
                    tokens.append(.command(String(next)))
                    i += 1
                }
            case "{":
                tokens.append(.openBrace); i += 1
            case "}":
                tokens.append(.closeBrace); i += 1
            case "[":
                tokens.append(.openBracket); i += 1
            case "]":
                tokens.append(.closeBracket); i += 1
            case "^":
                tokens.append(.caret); i += 1
            case "_":
                tokens.append(.underscore); i += 1
            case "&":
                tokens.append(.ampersand); i += 1
            case "%":
                while i < chars.count && chars[i] != "\n" { i += 1 }
            case " ", "\t", "\n", "\r":
                tokens.append(.whitespace); i += 1
            default:
                tokens.append(.text(ch)); i += 1
            }
        }
        return tokens
    }

    private struct Cursor {
        let tokens: [Token]
        var index = 0

        var current: Token? { index < tokens.count ? tokens[index] : nil }

        mutating func advance() -> Token? {
            guard index < tokens.count else { return nil }
            let t = tokens[index]
            index += 1
            return t
        }

        mutating func skipWhitespace() {
            while current == .whitespace { index += 1 }
        }

        mutating func parseSequence(stopAt: (Token) -> Bool) throws -> MathNode {
            var nodes: [MathNode] = []
            while let tok = current {
                if tok == .whitespace {
                    index += 1
                    continue
                }
                if stopAt(tok) { break }
                if tok == .closeBrace { break }
                let atom = try parseAtomWithScripts()
                nodes.append(atom)
            }
            if nodes.count == 1 { return nodes[0] }
            return .row(nodes)
        }

        mutating func parseGroupOrAtom() throws -> MathNode {
            skipWhitespace()
            guard let tok = current else { return .row([]) }
            if tok == .openBrace {
                index += 1
                let inner = try parseSequence(stopAt: { $0 == .closeBrace })
                if current == .closeBrace { index += 1 }
                return inner
            }
            return try parseSingleAtom()
        }

        mutating func parseRawBracedText() -> String {
            skipWhitespace()
            guard current == .openBrace else {
                if case .text(let ch) = advance() { return String(ch) }
                return ""
            }
            index += 1
            var depth = 1
            var result = ""
            while let tok = advance() {
                switch tok {
                case .openBrace:
                    depth += 1
                    result.append("{")
                case .closeBrace:
                    depth -= 1
                    if depth == 0 { return result }
                    result.append("}")
                case .text(let ch):
                    result.append(ch)
                case .whitespace:
                    result.append(" ")
                case .openBracket: result.append("[")
                case .closeBracket: result.append("]")
                case .caret: result.append("^")
                case .underscore: result.append("_")
                case .ampersand: result.append("&")
                case .newline: result.append("\n")
                case .command(let cmd):
                    if let sym = MathSymbols.lookup(cmd) {
                        result.append(sym.glyph)
                    } else {
                        result.append(cmd)
                    }
                }
            }
            return result
        }

        mutating func parseAtomWithScripts() throws -> MathNode {
            let base = try parseSingleAtom()
            var sub: MathNode?
            var sup: MathNode?

            while true {
                skipWhitespace()
                if current == .underscore {
                    index += 1
                    sub = try parseGroupOrAtom()
                } else if current == .caret {
                    index += 1
                    sup = try parseGroupOrAtom()
                } else {
                    break
                }
            }

            if sub == nil && sup == nil { return base }
            if case .largeOp(let sym, nil, nil) = base {
                return .largeOp(symbol: sym, sub: sub, sup: sup)
            }
            return .scripts(base: base, sub: sub, sup: sup)
        }

        mutating func parseSingleAtom() throws -> MathNode {
            skipWhitespace()
            guard let tok = advance() else { return .row([]) }
            switch tok {
            case .openBrace:
                let inner = try parseSequence(stopAt: { $0 == .closeBrace })
                if current == .closeBrace { index += 1 }
                return inner
            case .openBracket:
                return .symbol("[", kind: .ordinary)
            case .closeBracket:
                return .symbol("]", kind: .ordinary)
            case .text(let ch):
                if ch.isNumber { return .symbol(String(ch), kind: .number) }
                if ch.isLetter { return .symbol(String(ch), kind: .variable) }
                if "+-*/".contains(ch) { return .symbol(ch == "-" ? "−" : String(ch), kind: .binaryOp) }
                if "=<>".contains(ch) { return .symbol(String(ch), kind: .relation) }
                if ",;:".contains(ch) { return .symbol(String(ch), kind: .punctuation) }
                return .symbol(String(ch), kind: .ordinary)
            case .command(let cmd):
                return try parseCommand(cmd)
            case .caret, .underscore, .closeBrace, .ampersand, .newline, .whitespace:
                return .row([])
            }
        }

        mutating func parseCommand(_ cmd: String) throws -> MathNode {
            switch cmd {
            case "frac", "dfrac", "tfrac", "cfrac":
                let num = try parseGroupOrAtom()
                let den = try parseGroupOrAtom()
                return .fraction(numerator: num, denominator: den)

            case "sqrt":
                skipWhitespace()
                var optIndex: MathNode?
                if current == .openBracket {
                    index += 1
                    optIndex = try parseSequence(stopAt: { $0 == .closeBracket })
                    if current == .closeBracket { index += 1 }
                }
                let radicand = try parseGroupOrAtom()
                return .sqrt(index: optIndex, radicand: radicand)

            case "left":
                let leftDelim = parseDelimiter()
                let body = try parseSequence(stopAt: { tok in
                    if case .command("right") = tok { return true }
                    return false
                })
                var rightDelim = ""
                if case .command("right") = current {
                    index += 1
                    rightDelim = parseDelimiter()
                }
                return .delimited(left: leftDelim, body: body, right: rightDelim)

            case "begin":
                let envName = parseRawBracedText().trimmingCharacters(in: .whitespacesAndNewlines)
                return try parseEnvironment(envName)

            case "text", "textrm", "mathrm", "operatorname":
                return .text(parseRawBracedText(), style: .roman)
            case "textbf", "mathbf", "boldsymbol", "bm":
                return .text(parseRawBracedText(), style: .bold)
            case "textit", "mathit":
                return .text(parseRawBracedText(), style: .italic)
            case "mathbb":
                return .text(MathSymbols.blackboard(parseRawBracedText()), style: .blackboard)
            case "mathcal":
                return .text(parseRawBracedText(), style: .calligraphic)
            case "texttt", "mathtt":
                return .text(parseRawBracedText(), style: .monospace)

            case "hat", "widehat":
                return .accent(kind: .hat, body: try parseGroupOrAtom())
            case "bar":
                return .accent(kind: .bar, body: try parseGroupOrAtom())
            case "overline":
                return .accent(kind: .overline, body: try parseGroupOrAtom())
            case "underline":
                return .accent(kind: .underline, body: try parseGroupOrAtom())
            case "vec", "overrightarrow":
                return .accent(kind: .vec, body: try parseGroupOrAtom())
            case "tilde", "widetilde":
                return .accent(kind: .tilde, body: try parseGroupOrAtom())
            case "dot":
                return .accent(kind: .dot, body: try parseGroupOrAtom())
            case "ddot":
                return .accent(kind: .ddot, body: try parseGroupOrAtom())
            case "overbrace":
                return .accent(kind: .overbrace, body: try parseGroupOrAtom())
            case "underbrace":
                return .accent(kind: .underbrace, body: try parseGroupOrAtom())

            case "color", "textcolor":
                _ = parseRawBracedText() // skip color name
                if cmd == "textcolor" {
                    return try parseGroupOrAtom()
                }
                return .row([])

            case "limits", "nolimits", "displaystyle", "textstyle", "scriptstyle", "big", "Big", "bigg", "Bigg", "bigl", "bigr", "Bigl", "Bigr":
                return .row([])

            case ",": return .space(0.18)
            case ";", ":": return .space(0.28)
            case "!": return .space(-0.12)
            case " ": return .space(0.32)
            case "quad": return .space(0.9)
            case "qquad": return .space(1.8)

            default:
                if let op = MathSymbols.largeOperators[cmd] {
                    return .largeOp(symbol: op, sub: nil, sup: nil)
                }
                if let fn = MathSymbols.namedFunctions[cmd] {
                    return .text(fn, style: .roman)
                }
                if let sym = MathSymbols.lookup(cmd) {
                    return .symbol(sym.glyph, kind: sym.kind)
                }
                return .text(cmd, style: .roman)
            }
        }

        mutating func parseDelimiter() -> String {
            skipWhitespace()
            guard let tok = advance() else { return "" }
            switch tok {
            case .text("."): return ""
            case .text(let ch): return String(ch)
            case .openBracket: return "["
            case .closeBracket: return "]"
            case .command(let cmd):
                switch cmd {
                case "{", "lbrace": return "{"
                case "}", "rbrace": return "}"
                case "|", "Vert", "lVert", "rVert": return "‖"
                case "vert", "lvert", "rvert": return "|"
                case "langle": return "⟨"
                case "rangle": return "⟩"
                case "lfloor": return "⌊"
                case "rfloor": return "⌋"
                case "lceil": return "⌈"
                case "rceil": return "⌉"
                default: return MathSymbols.lookup(cmd)?.glyph ?? cmd
                }
            default:
                return ""
            }
        }

        mutating func parseEnvironment(_ name: String) throws -> MathNode {
            let kind: MathNode.MatrixKind
            switch name {
            case "pmatrix": kind = .paren
            case "bmatrix": kind = .bracket
            case "Bmatrix": kind = .brace
            case "vmatrix": kind = .pipe
            case "Vmatrix": kind = .doublePipe
            case "cases": kind = .cases
            case "align", "align*", "aligned", "gather", "gather*", "split": kind = .aligned
            default: kind = .plain
            }

            var rows: [[MathNode]] = []
            var currentRow: [MathNode] = []

            while let tok = current {
                if case .command("end") = tok {
                    index += 1
                    _ = parseRawBracedText()
                    break
                }
                let cell = try parseSequence(stopAt: { t in
                    if t == .ampersand || t == .newline { return true }
                    if case .command("end") = t { return true }
                    return false
                })
                currentRow.append(cell)

                if current == .ampersand {
                    index += 1
                } else if current == .newline {
                    index += 1
                    rows.append(currentRow)
                    currentRow = []
                }
            }
            if !currentRow.isEmpty {
                rows.append(currentRow)
            }
            return .matrix(kind: kind, rows: rows)
        }
    }
}

/// Comprehensive TeX math symbol and operator tables.
enum MathSymbols {
    static let largeOperators: [String: String] = [
        "sum": "∑", "prod": "∏", "coprod": "∐",
        "int": "∫", "iint": "∬", "iiint": "∭", "oint": "∮",
        "bigcup": "⋃", "bigcap": "⋂", "bigoplus": "⨁", "bigotimes": "⨂",
        "lim": "lim", "limsup": "lim sup", "liminf": "lim inf",
        "max": "max", "min": "min", "sup": "sup", "inf": "inf",
        "argmax": "arg max", "argmin": "arg min"
    ]

    static let namedFunctions: [String: String] = [
        "sin": "sin", "cos": "cos", "tan": "tan", "cot": "cot", "sec": "sec", "csc": "csc",
        "arcsin": "arcsin", "arccos": "arccos", "arctan": "arctan",
        "sinh": "sinh", "cosh": "cosh", "tanh": "tanh", "coth": "coth",
        "log": "log", "ln": "ln", "lg": "lg", "exp": "exp",
        "det": "det", "dim": "dim", "gcd": "gcd", "ker": "ker", "deg": "deg", "Pr": "Pr", "mod": "mod"
    ]

    static func lookup(_ cmd: String) -> (glyph: String, kind: MathNode.SymbolKind)? {
        if let g = greek[cmd] { return (g, .variable) }
        if let g = binaryOps[cmd] { return (g, .binaryOp) }
        if let g = relations[cmd] { return (g, .relation) }
        if let g = misc[cmd] { return (g, .ordinary) }
        return nil
    }

    static func blackboard(_ text: String) -> String {
        let map: [Character: Character] = [
            "C": "ℂ", "H": "ℍ", "N": "ℕ", "P": "ℙ", "Q": "ℚ", "R": "ℝ", "Z": "ℤ"
        ]
        return String(text.map { map[$0] ?? $0 })
    }

    private static let greek: [String: String] = [
        "alpha": "α", "beta": "β", "gamma": "γ", "delta": "δ", "epsilon": "ϵ", "varepsilon": "ε",
        "zeta": "ζ", "eta": "η", "theta": "θ", "vartheta": "ϑ", "iota": "ι", "kappa": "κ",
        "lambda": "λ", "mu": "μ", "nu": "ν", "xi": "ξ", "pi": "π", "varpi": "ϖ",
        "rho": "ρ", "varrho": "ϱ", "sigma": "σ", "varsigma": "ς", "tau": "τ", "upsilon": "υ",
        "phi": "ϕ", "varphi": "φ", "chi": "χ", "psi": "ψ", "omega": "ω",
        "Gamma": "Γ", "Delta": "Δ", "Theta": "Θ", "Lambda": "Λ", "Xi": "Ξ", "Pi": "Π",
        "Sigma": "Σ", "Upsilon": "Υ", "Phi": "Φ", "Psi": "Ψ", "Omega": "Ω"
    ]

    private static let binaryOps: [String: String] = [
        "pm": "±", "mp": "∓", "times": "×", "div": "÷", "cdot": "·", "ast": "∗", "star": "⋆",
        "circ": "∘", "bullet": "•", "oplus": "⊕", "ominus": "⊖", "otimes": "⊗", "odot": "⊙",
        "cup": "∪", "cap": "∩", "setminus": "∖", "wedge": "∧", "vee": "∨", "land": "∧", "lor": "∨"
    ]

    private static let relations: [String: String] = [
        "le": "≤", "leq": "≤", "ge": "≥", "geq": "≥", "ne": "≠", "neq": "≠",
        "approx": "≈", "equiv": "≡", "sim": "∼", "simeq": "≃", "cong": "≅", "propto": "∝",
        "ll": "≪", "gg": "≫", "in": "∈", "notin": "∉", "ni": "∋",
        "subset": "⊂", "supset": "⊃", "subseteq": "⊆", "supseteq": "⊇",
        "to": "→", "rightarrow": "→", "leftarrow": "←", "leftrightarrow": "↔",
        "Rightarrow": "⇒", "Leftarrow": "⇐", "Leftrightarrow": "⇔",
        "implies": "⟹", "iff": "⟺", "mapsto": "↦", "uparrow": "↑", "downarrow": "↓",
        "mid": "∣", "parallel": "∥", "perp": "⊥"
    ]

    private static let misc: [String: String] = [
        "infty": "∞", "partial": "∂", "nabla": "∇", "forall": "∀", "exists": "∃", "nexists": "∄",
        "emptyset": "∅", "varnothing": "∅", "neg": "¬", "lnot": "¬", "angle": "∠", "triangle": "△",
        "cdots": "⋯", "ldots": "…", "dots": "…", "vdots": "⋮", "ddots": "⋱",
        "hbar": "ℏ", "ell": "ℓ", "Re": "ℜ", "Im": "ℑ", "aleph": "ℵ", "wp": "℘",
        "prime": "′", "deg": "°", "checkmark": "✓", "dagger": "†", "ddagger": "‡",
        "{": "{", "}": "}", "%": "%", "$": "$", "#": "#", "&": "&", "_": "_",
        "langle": "⟨", "rangle": "⟩", "lfloor": "⌊", "rfloor": "⌋", "lceil": "⌈", "rceil": "⌉"
    ]
}

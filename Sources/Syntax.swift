import UIKit

/// Lightweight regex syntax highlighting that mutates attributes in place so the
/// text itself (and therefore the caret and IME state) is never replaced.
enum Syntax {

    private static let keywords: Set<String> = [
        // shell
        "if", "then", "else", "elif", "fi", "for", "while", "until", "do", "done",
        "case", "esac", "function", "return", "export", "local", "readonly", "echo",
        "cd", "ls", "cat", "grep", "awk", "sed", "chmod", "mkdir", "rm", "cp", "mv",
        "true", "false",
        // c / objc
        "int", "char", "float", "double", "void", "long", "short", "unsigned", "signed",
        "struct", "union", "enum", "typedef", "static", "const", "sizeof", "goto",
        "switch", "break", "continue", "default", "auto", "extern", "register", "volatile",
        "include", "define", "endif", "ifdef", "ifndef",
        // swift
        "let", "var", "func", "class", "struct", "enum", "protocol", "extension", "guard",
        "import", "self", "super", "init", "deinit", "throws", "try", "catch", "async",
        "await", "public", "private", "internal", "fileprivate", "static", "final",
        // python
        "def", "lambda", "pass", "raise", "except", "finally", "with", "as", "from",
        "None", "True", "False", "and", "or", "not", "in", "is", "global", "nonlocal",
        "yield", "assert", "del", "print", "range", "len", "str",
        // js
        "var", "new", "this", "typeof", "instanceof", "null", "undefined", "NaN",
        "console", "require", "module", "exports", "=>",
    ]

    private static let commentRegex = try! NSRegularExpression(pattern: "(^|\\s)(#(?!\\!).*)$|//.*$", options: [.anchorsMatchLines])
    private static let shebangRegex = try! NSRegularExpression(pattern: "^#!.*$", options: [.anchorsMatchLines])
    private static let stringRegex = try! NSRegularExpression(pattern: "\"(?:\\\\.|[^\"\\\\])*\"|'(?:\\\\.|[^'\\\\])*'")
    private static let numberRegex = try! NSRegularExpression(pattern: "\\b(0[xX][0-9a-fA-F]+|\\d+(?:\\.\\d+)?)\\b")
    private static let keywordRegex = try! NSRegularExpression(pattern: "[A-Za-z_][A-Za-z0-9_]*")

    static func apply(to storage: NSTextStorage, font: UIFont) {
        let full = NSRange(location: 0, length: storage.length)
        guard full.length > 0 else { return }
        let ns = storage.string as NSString
        guard full.length < 120_000 else {
            storage.setAttributes([.font: font, .foregroundColor: Theme.uiText], range: full)
            return
        }

        storage.beginEditing()
        storage.setAttributes([
            .font: font,
            .foregroundColor: Theme.uiText,
            .paragraphStyle: paragraphStyle(),
        ], range: full)

        var protected: [NSRange] = []

        func paint(_ regex: NSRegularExpression, _ color: UIColor, skipInside: Bool = false) {
            regex.enumerateMatches(in: ns as String, options: [], range: full) { match, _, _ in
                guard let m = match else { return }
                var r = m.range
                if r.location == NSNotFound || r.length == 0 { return }
                if skipInside {
                    for p in protected {
                        if NSIntersectionRange(p, r).length > 0 { return }
                    }
                }
                if r.location + r.length > storage.length { return }
                storage.addAttribute(.foregroundColor, value: color, range: r)
                protected.append(r)
            }
        }

        paint(shebangRegex, Theme.uiAccent)
        paint(commentRegex, Theme.uiComment)
        paint(stringRegex, Theme.uiString, skipInside: true)
        paint(numberRegex, Theme.uiNumber, skipInside: true)
        paintKeywords(keywordRegex, ns: ns, storage: storage, full: full, protected: protected)

        storage.endEditing()
    }

    private static func paragraphStyle() -> NSParagraphStyle {
        let p = NSMutableParagraphStyle()
        p.lineSpacing = 1.5
        p.defaultTabInterval = 28
        return p
    }
}

extension Syntax {
    /// Variant that only paints identifiers matching a keyword list, skipping
    /// ranges already claimed by comments and strings.
    fileprivate static func paintKeywords(_ regex: NSRegularExpression, ns: NSString, storage: NSTextStorage, full: NSRange, protected: [NSRange]) {
        regex.enumerateMatches(in: ns as String, options: [], range: full) { match, _, _ in
            guard let m = match else { return }
            let r = m.range
            guard r.location != NSNotFound, r.length > 0, r.location + r.length <= storage.length else { return }
            let word = ns.substring(with: r)
            guard keywords.contains(word) else { return }
            for p in protected {
                if NSIntersectionRange(p, r).length > 0 { return }
            }
            storage.addAttribute(.foregroundColor, value: Theme.uiKeyword, range: r)
        }
    }
}

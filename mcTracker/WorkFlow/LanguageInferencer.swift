import Foundation

/// Pure fallback for `language` derivation when no `Rules` rule captured one.
/// Scans the window title for a known file-extension and maps it to a
/// human-readable language label. Returns nil when no recognised extension
/// is found.
///
/// This intentionally does NOT depend on any AX / file-system state — it
/// only inspects the string. That makes it fully unit-testable and safe to
/// call from any thread.
enum LanguageInferencer {
    /// Map from lowercased file extension → display language name.
    /// Keep the list focused on what's actually surfaced in window titles.
    static let extensionToLanguage: [String: String] = [
        // Apple
        "swift": "Swift",
        "m": "Objective-C", "mm": "Objective-C++",
        "h": "C/C++ Header", "hpp": "C/C++ Header",
        "c": "C", "cpp": "C++", "cc": "C++", "cxx": "C++",
        "metal": "Metal",
        // Web frontend
        "ts": "TypeScript", "tsx": "TypeScript",
        "js": "JavaScript", "jsx": "JavaScript", "mjs": "JavaScript", "cjs": "JavaScript",
        "html": "HTML", "htm": "HTML",
        "css": "CSS", "scss": "SCSS", "less": "Less",
        "vue": "Vue", "svelte": "Svelte",
        // JVM
        "kt": "Kotlin", "kts": "Kotlin",
        "java": "Java",
        "scala": "Scala",
        "groovy": "Groovy",
        // Go / Rust / Zig
        "go": "Go",
        "rs": "Rust",
        "zig": "Zig",
        // Python / Ruby / Perl / PHP
        "py": "Python", "pyi": "Python",
        "rb": "Ruby",
        "pl": "Perl", "pm": "Perl",
        "php": "PHP",
        // .NET
        "cs": "C#",
        "fs": "F#", "fsx": "F#",
        "vb": "Visual Basic",
        // Shell
        "sh": "Shell", "bash": "Shell", "zsh": "Shell", "fish": "Shell",
        // Data / config
        "json": "JSON",
        "yaml": "YAML", "yml": "YAML",
        "toml": "TOML",
        "xml": "XML",
        "sql": "SQL",
        "proto": "Protobuf",
        "graphql": "GraphQL", "gql": "GraphQL",
        // Markup / docs
        "md": "Markdown", "markdown": "Markdown",
        "rst": "reStructuredText",
        "tex": "LaTeX",
        // Misc
        "dart": "Dart",
        "lua": "Lua",
        "r": "R",
        "ex": "Elixir", "exs": "Elixir",
        "erl": "Erlang",
        "hs": "Haskell",
        "clj": "Clojure", "cljs": "Clojure",
        "ml": "OCaml", "mli": "OCaml",
        "nim": "Nim",
        "cr": "Crystal",
        "jl": "Julia",
        "v": "V",
        "sol": "Solidity",
        // Build / infra
        "tf": "Terraform",
        "dockerfile": "Dockerfile",
        "makefile": "Makefile",
        "cmake": "CMake",
        "gradle": "Gradle",
    ]

    private static let extensionRegex: NSRegularExpression = {
        // Capture the trailing-most file-extension-like token in the string.
        // Allows up to 12 chars in the extension to cover oddballs like `.dockerfile`.
        try! NSRegularExpression(pattern: #"\.([A-Za-z0-9_]{1,12})\b(?!.*\.[A-Za-z0-9_]{1,12}\b)"#)
    }()

    /// Maps a raw token (typically a regex capture like `swift`, `kt`, `tsx`)
    /// to the display language name (`Swift`, `Kotlin`, `TypeScript`). If
    /// the token isn't a recognised extension, it's returned unchanged —
    /// that way rules can emit `"language": "Markdown"` literally and we
    /// don't lose information.
    static func normalize(_ input: String?) -> String? {
        guard let s = input, !s.isEmpty else { return nil }
        if let mapped = extensionToLanguage[s.lowercased()] { return mapped }
        return s
    }

    /// Returns a human-readable language name when `text` ends with (or
    /// prominently features) a recognised file extension, else nil.
    static func language(from text: String?) -> String? {
        guard let text, !text.isEmpty else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        // Walk every extension-like token in the string; return the last one
        // that maps to a known language. (Most title formats keep the active
        // file's name at the end or middle, e.g. "WorkFlow — Foo.swift".)
        var lastHit: String?
        extensionRegex.enumerateMatches(in: text, range: range) { match, _, _ in
            guard let match,
                  let captureRange = Range(match.range(at: 1), in: text) else { return }
            let ext = String(text[captureRange]).lowercased()
            if let lang = extensionToLanguage[ext] {
                lastHit = lang
            }
        }
        return lastHit
    }
}

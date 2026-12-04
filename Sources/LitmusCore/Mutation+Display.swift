internal import AemiText
internal import Foundation

extension Mutation {
    /// The replacement as it reads when the mutant is active, for people and agents: a clause replacement carries
    /// `SchemaWriter.clauseGuardPlaceholder`, which the schema turns into "this mutant is not active". Here it is
    /// `false`, and what that decides is folded away: `let x = nil`, not `let x = <guard> ? x : nil`. `replacement`
    /// itself stays as the schema needs it, and it is what identifies the mutant.
    public var displayReplacement: String {
        guard replacement.contains(SchemaWriter.clauseGuardPlaceholder) else { return replacement }
        return Self.folded(replacement.replacingOccurrences(of: SchemaWriter.clauseGuardPlaceholder, with: "false"))
    }

    /// `text` with the forms a `false` guard decides folded: `if false { a } else { b }` to `b`, `if false { a }` to
    /// nothing, `false ? a : b` to `b` (`a` a name or `nil`), `(c) && false` to `false`. Anything else is left as it is.
    static func folded(_ text: String) -> String {
        var result = text
        if result.hasPrefix("if false {"), let chosen = elseBranch(of: result) { result = chosen }
        while let range = result.range(of: #"false \? (?:[A-Za-z_][A-Za-z0-9_]*|nil) : "#, options: .regularExpression)
        {
            result.removeSubrange(range)
        }
        while let range = result.range(of: ") && false") {
            guard let open = openingParenthesis(in: result, closingAt: range.lowerBound) else { break }
            result.replaceSubrange(open..<range.upperBound, with: "false")
        }
        return result
    }

    /// For `if false { a } else { b }`, `b`; for `if false { a }`, the empty string; nil when the braces do not
    /// balance.
    private static func elseBranch(of text: String) -> String? {
        guard let thenOpen = text.firstIndex(of: "{"), let thenClose = matchingBrace(in: text, from: thenOpen) else {
            return nil
        }
        let rest = text[text.index(after: thenClose)...]
        if rest.allSatisfy(\.isWhitespace) { return "" }
        let elsePart = rest.drop(while: \.isWhitespace)
        guard elsePart.hasPrefix("else"), let elseOpen = elsePart.firstIndex(of: "{"),
            let elseClose = matchingBrace(in: text, from: elseOpen),
            text[text.index(after: elseClose)...].allSatisfy(\.isWhitespace)
        else { return nil }
        return text[text.index(after: elseOpen)..<elseClose].trimmedHorizontalWhitespace
    }

    private static func matchingBrace(in text: String, from open: String.Index) -> String.Index? {
        var depth = 0
        var index = open
        while index < text.endIndex {
            switch text[index] {
            case "{": depth += 1
            case "}":
                depth -= 1
                if depth == 0 { return index }
            default: break
            }
            index = text.index(after: index)
        }
        return nil
    }

    /// The `(` that the `)` at `close` closes.
    private static func openingParenthesis(in text: String, closingAt close: String.Index) -> String.Index? {
        var depth = 0
        var index = close
        while true {
            switch text[index] {
            case ")": depth += 1
            case "(":
                depth -= 1
                if depth == 0 { return index }
            default: break
            }
            guard index > text.startIndex else { return nil }
            index = text.index(before: index)
        }
    }
}

/// Splits a typed command into words, keeping quoted parts together. Nothing is expanded or run.
public enum ShellWords {
    public static func split(_ text: String) -> [String] {
        var words: [String] = [], word = "", quote: Character?, started = false, escaped = false
        for c in text {
            if escaped { word.append(c); escaped = false; continue }
            if c == "\\", quote != "'" { escaped = true; started = true; continue }
            if let q = quote {
                if c == q { quote = nil } else { word.append(c) }
            } else if c == "\"" || c == "'" {
                quote = c; started = true
            } else if c == " " || c == "\t" {
                if started || !word.isEmpty { words.append(word); word = ""; started = false }
            } else { word.append(c) }
        }
        if started || !word.isEmpty { words.append(word) }
        return words
    }
}

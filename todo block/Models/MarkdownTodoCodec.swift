import Foundation

struct MarkdownTodoEntry: Equatable, Codable {
    let title: String
    let isCompleted: Bool
    let indentLevel: Int

    var needsOriginalText: Bool {
        title.first?.isWhitespace == true || title.last?.isWhitespace == true || title.contains(where: \.isNewline)
    }
}

enum MarkdownTodoCodec {
    private static let indentUnit = 2
    private static let listLineRegex = try! NSRegularExpression(pattern: #"^([ \t]*)(?:[-*+]|\d+\.)\s+(?:\[( |x|X)\]\s+)?(.*)$"#)

    static func entries(for items: [TodoItemSnapshot]) -> [MarkdownTodoEntry] {
        let base = items.lazy.map(\.indentLevel).min() ?? 0
        return items.map {
            MarkdownTodoEntry(title: $0.title, isCompleted: $0.isCompleted, indentLevel: $0.indentLevel - base)
        }
    }

    static func encode(_ entries: [MarkdownTodoEntry]) -> String {
        entries.map { item in
            let indent = String(repeating: " ", count: item.indentLevel * indentUnit)
            let checkbox = item.isCompleted ? "[x]" : "[ ]"
            return "\(indent)- \(checkbox) \(item.title)"
        }.joined(separator: "\n")
    }

    static func decode(
        _ markdown: String, baseIndentLevel: Int = 0, maxIndentLevel: Int = TodoItem.maxIndentLevel, original: Data? = nil
    ) -> [MarkdownTodoEntry] {
        let entries: [MarkdownTodoEntry]
        if let original, let rows = try? JSONDecoder().decode([MarkdownTodoEntry].self, from: original),
            rows.allSatisfy({ (0...TodoItem.maxIndentLevel).contains($0.indentLevel) }), encode(rows) == markdown
        {
            entries = rows
        } else {
            entries = markdown.split(whereSeparator: \.isNewline).compactMap { parse(line: String($0)) }
        }
        return entries.map { parsed in
            let finalIndent = clamp(parsed.indentLevel + baseIndentLevel, max: maxIndentLevel)
            return MarkdownTodoEntry(title: parsed.title, isCompleted: parsed.isCompleted, indentLevel: finalIndent)
        }
    }

    private static func parse(line: String) -> MarkdownTodoEntry? {
        let nsLine = line as NSString
        let fullRange = NSRange(location: 0, length: nsLine.length)
        guard let match = listLineRegex.firstMatch(in: line, range: fullRange) else { return nil }

        let leadingWhitespace = nsLine.substring(with: match.range(at: 1))
        let indentSpaces = countIndentSpaces(in: leadingWhitespace)
        let indentLevel = indentSpaces / indentUnit

        let isCompleted: Bool
        if match.range(at: 2).location != NSNotFound {
            let marker = nsLine.substring(with: match.range(at: 2))
            isCompleted = marker.lowercased() == "x"
        } else {
            isCompleted = false
        }

        let title = nsLine.substring(with: match.range(at: 3)).trimmingCharacters(in: .whitespaces)
        return MarkdownTodoEntry(title: title, isCompleted: isCompleted, indentLevel: indentLevel)
    }

    private static func countIndentSpaces(in text: String) -> Int {
        text.reduce(into: 0) { result, char in if char == "\t" { result += indentUnit } else if char == " " { result += 1 } }
    }

    private static func clamp(_ value: Int, max maxValue: Int) -> Int { min(max(0, value), maxValue) }
}

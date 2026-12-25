public struct GitDiff: Sendable {
    public enum Kind: Sendable { case context, removed, added, note }

    public struct Line: Sendable {
        public let oldNumber: Int?
        public let newNumber: Int?
        public let kind: Kind
        public let text: String
    }

    public struct Hunk: Sendable {
        public let header: String
        public fileprivate(set) var lines: [Line]
        fileprivate var patch: String
    }

    public let hunks: [Hunk]
    public let isBinary: Bool
    private let fileHeader: String

    public func patch(forHunk index: Int) -> String? {
        guard hunks.indices.contains(index) else { return nil }
        return fileHeader + hunks[index].patch
    }

    public func patch(forHunk index: Int, selectedLines: Set<Int>, reversing: Bool) -> String? {
        guard hunks.indices.contains(index) else { return nil }
        let hunk = hunks[index]
        var result = fileHeader + hunk.header + "\n"
        var keptPrevious = false
        var hasChanges = false
        for (offset, line) in hunk.lines.enumerated() {
            switch line.kind {
            case .context:
                result += " " + line.text + "\n"
                keptPrevious = true
            case .note:
                if keptPrevious { result += line.text + "\n" }
            case .added, .removed:
                let addition = line.kind == .added
                if selectedLines.contains(offset) {
                    result += (addition ? "+" : "-") + line.text + "\n"
                    keptPrevious = true
                    hasChanges = true
                } else if addition == reversing {
                    result += " " + line.text + "\n"
                    keptPrevious = true
                } else {
                    keptPrevious = false
                }
            }
        }
        return hasChanges ? result : nil
    }

    public init(_ patch: String) {
        var parsed: [Hunk] = []
        var old = 0
        var new = 0
        var binary = false
        var prefix = ""
        for part in patch.utf8.split(separator: 10, omittingEmptySubsequences: false) {
            let line = String(decoding: part, as: UTF8.self)
            if line.hasPrefix("@@ ") {
                let fields = line.split(separator: " ")
                guard fields.count >= 4,
                      let oldStart = Int(fields[1].dropFirst().prefix { $0 != "," }),
                      let newStart = Int(fields[2].dropFirst().prefix { $0 != "," }) else { continue }
                old = oldStart
                new = newStart
                parsed.append(Hunk(header: line, lines: [], patch: line + "\n"))
                continue
            }
            if parsed.isEmpty, line.hasPrefix("Binary files ") || line == "GIT binary patch" {
                binary = true
            }
            guard !parsed.isEmpty else {
                prefix += line + "\n"
                continue
            }
            let entry: Line
            switch line.first {
            case " ":
                entry = Line(oldNumber: old, newNumber: new, kind: .context, text: String(line.dropFirst()))
                old += 1
                new += 1
            case "-":
                entry = Line(oldNumber: old, newNumber: nil, kind: .removed, text: String(line.dropFirst()))
                old += 1
            case "+":
                entry = Line(oldNumber: nil, newNumber: new, kind: .added, text: String(line.dropFirst()))
                new += 1
            case "\\":
                entry = Line(oldNumber: nil, newNumber: nil, kind: .note, text: line)
            default:
                continue
            }
            parsed[parsed.count - 1].lines.append(entry)
            parsed[parsed.count - 1].patch += line + "\n"
        }
        fileHeader = prefix
        hunks = parsed
        isBinary = binary
    }
}

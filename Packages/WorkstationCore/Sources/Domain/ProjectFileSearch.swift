import Foundation

/// Arquivo ou pasta do projeto, com o caminho relativo à pasta da sessão.
public struct ProjectEntry: Hashable, Sendable, Identifiable {
    public var path: String
    public var isDirectory: Bool
    public var id: String { path }

    public init(path: String, isDirectory: Bool) {
        self.path = path
        self.isDirectory = isDirectory
    }

    public var name: String { path.split(separator: "/").last.map(String.init) ?? path }
    /// Pasta que contém o item; vazia na raiz.
    public var folder: String { path.lastIndex(of: "/").map { String(path[..<$0]) } ?? "" }
}

/// Lista de arquivos preparada para a busca do menu `@`. As pastas vêm dos caminhos dos arquivos.
public struct ProjectFileIndex: Sendable {
    /// Mesmo limite do T3 Code: acima disso, o projeto é grande demais para uma lista digitada.
    public static let defaultLimit = 25_000

    private struct Key: Sendable {
        var path: [UInt8]
        var nameStart: Int
        var depth: Int
    }

    public let entries: [ProjectEntry]
    private let keys: [Key]
    /// Memória aproximada, para o limite do cache.
    public let byteCount: Int

    /// Caminhos relativos; os terminados em `/` são pastas.
    public init(files: [String], limit: Int = defaultLimit) {
        var seen = Set<String>()
        var entries: [ProjectEntry] = []
        func add(_ path: String, isDirectory: Bool) {
            guard entries.count < limit, !path.isEmpty, seen.insert(path).inserted else { return }
            entries.append(ProjectEntry(path: path, isDirectory: isDirectory))
        }
        for file in files {
            guard entries.count < limit else { break }
            let isDirectory = file.hasSuffix("/")
            let path = isDirectory ? String(file.dropLast()) : file
            var parent = ProjectEntry(path: path, isDirectory: false).folder
            var parents: [String] = []
            while !parent.isEmpty, !seen.contains(parent) {
                parents.append(parent)
                parent = ProjectEntry(path: parent, isDirectory: true).folder
            }
            for folder in parents.reversed() { add(folder, isDirectory: true) }
            add(path, isDirectory: isDirectory)
        }
        self.entries = entries
        keys = entries.map { entry in
            let path = Self.fold(entry.path)
            return Key(path: path, nameStart: path.lastIndex(of: Self.slash).map { $0 + 1 } ?? 0,
                       depth: path.count { $0 == Self.slash })
        }
        byteCount = entries.reduce(0) { $0 + $1.path.utf8.count * 2 + 96 }
    }

    /// Nome exato, começo do nome, trecho do nome, trecho do caminho e, por fim, letras em sequência.
    public func search(_ query: String, limit: Int) -> [ProjectEntry] {
        var text = query
        while text.hasPrefix("./") { text.removeFirst(2) }
        let needle = Self.fold(text)
        var found: [(index: Int, rank: Int, weight: Int)] = []
        for (index, key) in keys.enumerated() {
            if needle.isEmpty {
                found.append((index, 0, key.depth))
            } else if let rank = Self.rank(needle, in: key) {
                found.append((index, rank, key.path.count))
            }
        }
        found.sort { a, b in
            if a.rank != b.rank { return a.rank < b.rank }
            if a.weight != b.weight { return a.weight < b.weight }
            return entries[a.index].path < entries[b.index].path
        }
        return found.prefix(limit).map { entries[$0.index] }
    }

    private static let slash = UInt8(ascii: "/")

    private static func fold(_ text: String) -> [UInt8] {
        Array(text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).utf8)
    }

    private static func rank(_ needle: [UInt8], in key: Key) -> Int? {
        if needle.contains(slash) {
            if key.path.starts(with: needle) { return 1 }
        } else {
            let name = key.path[key.nameStart...]
            if name.elementsEqual(needle) { return 0 }
            if name.starts(with: needle) { return 1 }
            if contains(needle, in: name) { return 2 }
        }
        if contains(needle, in: key.path[...]) { return 3 }
        // Uma ou duas letras em sequência existem em quase todo caminho.
        return needle.count >= 3 && isSubsequence(needle, of: key.path) ? 4 : nil
    }

    private static func contains(_ needle: [UInt8], in text: ArraySlice<UInt8>) -> Bool {
        guard text.count >= needle.count else { return false }
        for start in text.startIndex...(text.endIndex - needle.count) where text[start] == needle[0] {
            if text[start..<(start + needle.count)].elementsEqual(needle) { return true }
        }
        return false
    }

    private static func isSubsequence(_ needle: [UInt8], of text: [UInt8]) -> Bool {
        var next = 0
        for byte in text where byte == needle[next] {
            next += 1
            if next == needle.count { return true }
        }
        return false
    }
}

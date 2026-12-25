import Foundation

/// Leitura dos arquivos de controle do Git (`.git`, `MERGE_HEAD`…), para consultas que não precisam de um processo.
public struct GitMetadataFiles: Sendable {
    let exists: @Sendable (String) -> Bool
    /// Conteúdo de um arquivo; `nil` quando não existe ou é uma pasta.
    let read: @Sendable (String) -> String?

    let modified: @Sendable (String) -> Date?

    public init(exists: @escaping @Sendable (String) -> Bool = { FileManager.default.fileExists(atPath: $0) },
                read: @escaping @Sendable (String) -> String? = { try? String(contentsOfFile: $0, encoding: .utf8) },
                modified: @escaping @Sendable (String) -> Date? = {
                    (try? FileManager.default.attributesOfItem(atPath: $0))?[.modificationDate] as? Date
                }) {
        self.exists = exists
        self.read = read
        self.modified = modified
    }

    /// Pasta do Git da raiz `root`, seguindo o arquivo `.git` das worktrees. `nil` quando só o Git sabe responder:
    /// pasta que não é a raiz ou referências guardadas em `reftable`, fora dos arquivos.
    func gitDirectory(of root: String) -> String? {
        let entry = root + "/.git"
        guard exists(entry) else { return nil }
        var folder = entry
        if let link = read(entry) {
            guard link.hasPrefix("gitdir: ") else { return nil }
            let path = link.dropFirst("gitdir: ".count).trimmingCharacters(in: .newlines)
            folder = URL(fileURLWithPath: path.hasPrefix("/") ? path : root + "/" + path).standardizedFileURL.path
        }
        guard exists(folder + "/HEAD"), !exists(folder + "/reftable") else { return nil }
        return folder
    }
}

import Foundation

/// Leitura e gravação do arquivo em conflito, separadas para os testes não tocarem no disco.
public struct GitWorkingFiles: Sendable {
    /// `nil` quando o arquivo não existe.
    let read: @Sendable (URL) throws -> Data?
    let write: @Sendable (Data, URL) throws -> Void

    public init(
        read: @escaping @Sendable (URL) throws -> Data? = { file in
            do { return try Data(contentsOf: file) }
            catch let error as CocoaError where error.code == .fileReadNoSuchFile { return nil }
        },
        write: @escaping @Sendable (Data, URL) throws -> Void = { try $0.write(to: $1, options: .atomic) }
    ) {
        self.read = read
        self.write = write
    }
}

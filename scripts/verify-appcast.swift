// Confere o appcast com a chave pública que está no app: assinatura do próprio arquivo e do DMG.
// Uso: swift scripts/verify-appcast.swift <appcast.xml> <arquivo.dmg> <chave pública em Base64>
import CryptoKit
import Foundation

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("\(message)\n".utf8))
    exit(1)
}

let arguments = CommandLine.arguments
guard arguments.count == 4,
      let feed = try? Data(contentsOf: URL(fileURLWithPath: arguments[1])),
      let image = try? Data(contentsOf: URL(fileURLWithPath: arguments[2])),
      let rawKey = Data(base64Encoded: arguments[3]),
      let key = try? Curve25519.Signing.PublicKey(rawRepresentation: rawKey) else {
    fail("Appcast, DMG ou chave pública ausente ou inválido.")
}

func isValid(_ signature: Substring, for data: Data) -> Bool {
    Data(base64Encoded: String(signature)).map { key.isValidSignature($0, for: data) } ?? false
}

// O Sparkle assina tudo o que vem antes do bloco final.
guard let start = feed.range(of: Data("<!-- sparkle-signatures:\n".utf8), options: .backwards)?.lowerBound,
      let block = String(data: feed[start...], encoding: .utf8),
      let feedSignature = block.firstMatch(of: #/edSignature: (\S+)/#)?.1,
      isValid(feedSignature, for: Data(feed[..<start])) else {
    fail("O appcast não está assinado com a chave do app.")
}

let signatures = String(decoding: feed[..<start], as: UTF8.self).matches(of: #/<enclosure [^>]*sparkle:edSignature="([^"]+)"/#).map(\.1)
guard signatures.count == 1, isValid(signatures[0], for: image) else {
    fail("O DMG não está assinado com a chave do app.")
}

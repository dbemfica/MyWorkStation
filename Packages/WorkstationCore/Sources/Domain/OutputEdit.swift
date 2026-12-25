import Foundation

/// Menor troca que leva a saída já mostrada à atual: linhas descartadas no início e texto novo no fim.
/// As medidas são em UTF-16, a unidade do `NSTextStorage`.
public struct OutputEdit: Hashable, Sendable {
    public let removedPrefix: Int
    public let removedSuffix: Int
    public let inserted: String

    public var isEmpty: Bool { removedPrefix == 0 && removedSuffix == 0 && inserted.isEmpty }

    /// `droppedLines` é só uma dica do que saiu do início: o texto é comparado, e uma dica errada custa apenas mais escrita.
    public init(from old: String, to new: String, droppedLines: Int = 0) {
        var old = old, new = new
        let (start, common) = old.withUTF8 { old in
            new.withUTF8 { new in
                let start = Self.end(ofLines: droppedLines, in: old)
                return (start, Self.commonPrefix(UnsafeBufferPointer(rebasing: old[start...]), new))
            }
        }
        let from = old.utf8.index(old.startIndex, offsetBy: start)
        let kept = old.utf8.index(from, offsetBy: common)
        removedPrefix = old.utf16.distance(from: old.startIndex, to: from)
        removedSuffix = old.utf16.distance(from: kept, to: old.endIndex)
        inserted = String(new[new.utf8.index(new.startIndex, offsetBy: common)...])
    }

    /// Byte logo depois das primeiras `count` linhas.
    private static func end(ofLines count: Int, in text: UnsafeBufferPointer<UInt8>) -> Int {
        var left = count
        var index = 0
        while left > 0, index < text.count {
            if text[index] == UInt8(ascii: "\n") { left -= 1 }
            index += 1
        }
        return index
    }

    /// Bytes iguais no início dos dois textos, sem partir um caractere Unicode.
    private static func commonPrefix(_ a: UnsafeBufferPointer<UInt8>, _ b: UnsafeBufferPointer<UInt8>) -> Int {
        let limit = min(a.count, b.count)
        guard limit > 0, let left = a.baseAddress, let right = b.baseAddress else { return 0 }
        let block = 4096
        var count = 0
        while count + block <= limit, memcmp(left + count, right + count, block) == 0 { count += block }
        while count < limit, a[count] == b[count] { count += 1 }
        func splits(_ text: UnsafeBufferPointer<UInt8>) -> Bool { count < text.count && text[count] & 0xC0 == 0x80 }
        while count > 0, splits(a) || splits(b) { count -= 1 }
        return count
    }
}

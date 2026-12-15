import Foundation

/// A decoded bencode value. Byte strings are kept as raw `Data`; torrent metadata
/// is untrusted input, so nothing here assumes the bytes are valid UTF-8.
public indirect enum BencodeValue: Equatable, Sendable {
    case integer(Int64)
    case bytes(Data)
    case list([BencodeValue])
    case dictionary([Data: BencodeValue])

    public var integerValue: Int64? {
        if case .integer(let v) = self { return v }
        return nil
    }

    public var dataValue: Data? {
        if case .bytes(let d) = self { return d }
        return nil
    }

    /// Lossless UTF-8 decode, or nil when the bytes are not valid UTF-8.
    public var stringValue: String? {
        guard case .bytes(let d) = self else { return nil }
        return String(data: d, encoding: .utf8)
    }

    public var listValue: [BencodeValue]? {
        if case .list(let l) = self { return l }
        return nil
    }

    public var dictionaryValue: [Data: BencodeValue]? {
        if case .dictionary(let d) = self { return d }
        return nil
    }

    public subscript(key: String) -> BencodeValue? {
        guard case .dictionary(let d) = self else { return nil }
        return d[Data(key.utf8)]
    }
}

public struct BencodeDecoder: Sendable {
    public struct Limits: Sendable {
        public var maxDepth: Int
        public var maxItems: Int
        public var maxStringLength: Int

        public init(maxDepth: Int = 64, maxItems: Int = 2_000_000, maxStringLength: Int = 64 * 1024 * 1024) {
            self.maxDepth = maxDepth
            self.maxItems = maxItems
            self.maxStringLength = maxStringLength
        }

        public static let `default` = Limits()
    }

    public enum DecodingError: Error, Equatable, Sendable {
        case unexpectedEnd
        case invalidInteger(offset: Int)
        case invalidStringLength(offset: Int)
        case stringTooLong(offset: Int)
        case unexpectedByte(UInt8, offset: Int)
        case nestingTooDeep
        case tooManyItems
        case nonStringKey(offset: Int)
        case duplicateKey(offset: Int)
        case trailingData(offset: Int)
    }

    public struct Result: Sendable {
        public let value: BencodeValue
        /// Byte range of the top-level `info` dictionary, used for info-hash computation.
        public let infoRange: Range<Int>?
    }

    public let limits: Limits

    public init(limits: Limits = .default) {
        self.limits = limits
    }

    public func decode(_ data: Data) throws -> BencodeValue {
        try decodeWithInfoRange(data).value
    }

    public func decodeWithInfoRange(_ data: Data) throws -> Result {
        var parser = Parser(bytes: [UInt8](data), limits: limits)
        let value = try parser.parseValue(depth: 0)
        if parser.position != parser.bytes.count {
            throw DecodingError.trailingData(offset: parser.position)
        }
        return Result(value: value, infoRange: parser.infoRange)
    }

    private struct Parser {
        let bytes: [UInt8]
        let limits: Limits
        var position = 0
        var itemCount = 0
        var infoRange: Range<Int>?

        init(bytes: [UInt8], limits: Limits) {
            self.bytes = bytes
            self.limits = limits
        }

        mutating func peek() throws -> UInt8 {
            guard position < bytes.count else { throw DecodingError.unexpectedEnd }
            return bytes[position]
        }

        mutating func countItem() throws {
            itemCount += 1
            if itemCount > limits.maxItems { throw DecodingError.tooManyItems }
        }

        mutating func parseValue(depth: Int) throws -> BencodeValue {
            guard depth <= limits.maxDepth else { throw DecodingError.nestingTooDeep }
            try countItem()
            let byte = try peek()
            switch byte {
            case UInt8(ascii: "i"):
                return .integer(try parseInteger())
            case UInt8(ascii: "l"):
                position += 1
                var items: [BencodeValue] = []
                while try peek() != UInt8(ascii: "e") {
                    items.append(try parseValue(depth: depth + 1))
                }
                position += 1
                return .list(items)
            case UInt8(ascii: "d"):
                position += 1
                var dict: [Data: BencodeValue] = [:]
                while try peek() != UInt8(ascii: "e") {
                    let keyOffset = position
                    guard let first = bytes[safe: position], first >= UInt8(ascii: "0"), first <= UInt8(ascii: "9") else {
                        throw DecodingError.nonStringKey(offset: keyOffset)
                    }
                    let key = try parseBytes()
                    let valueStart = position
                    let value = try parseValue(depth: depth + 1)
                    if dict[key] != nil { throw DecodingError.duplicateKey(offset: keyOffset) }
                    if depth == 0, key == Data("info".utf8) {
                        infoRange = valueStart..<position
                    }
                    dict[key] = value
                }
                position += 1
                return .dictionary(dict)
            case UInt8(ascii: "0")...UInt8(ascii: "9"):
                return .bytes(try parseBytes())
            default:
                throw DecodingError.unexpectedByte(byte, offset: position)
            }
        }

        mutating func parseInteger() throws -> Int64 {
            let start = position
            position += 1 // 'i'
            var negative = false
            if try peek() == UInt8(ascii: "-") {
                negative = true
                position += 1
            }
            let digitsStart = position
            var value: Int64 = 0
            while let b = bytes[safe: position], b >= UInt8(ascii: "0"), b <= UInt8(ascii: "9") {
                let digit = Int64(b - UInt8(ascii: "0"))
                let (m, o1) = value.multipliedReportingOverflow(by: 10)
                let (s, o2) = m.addingReportingOverflow(digit)
                if o1 || o2 { throw DecodingError.invalidInteger(offset: start) }
                value = s
                position += 1
            }
            let digitCount = position - digitsStart
            guard digitCount > 0, try peek() == UInt8(ascii: "e") else {
                throw DecodingError.invalidInteger(offset: start)
            }
            // Leading zeros and "-0" are not canonical bencode.
            if digitCount > 1 && bytes[digitsStart] == UInt8(ascii: "0") {
                throw DecodingError.invalidInteger(offset: start)
            }
            if negative && value == 0 { throw DecodingError.invalidInteger(offset: start) }
            position += 1 // 'e'
            return negative ? -value : value
        }

        mutating func parseBytes() throws -> Data {
            let start = position
            var length = 0
            var digitCount = 0
            while let b = bytes[safe: position], b >= UInt8(ascii: "0"), b <= UInt8(ascii: "9") {
                length = length * 10 + Int(b - UInt8(ascii: "0"))
                digitCount += 1
                if length > limits.maxStringLength { throw DecodingError.stringTooLong(offset: start) }
                position += 1
            }
            guard digitCount > 0, try peek() == UInt8(ascii: ":") else {
                throw DecodingError.invalidStringLength(offset: start)
            }
            if digitCount > 1 && bytes[start] == UInt8(ascii: "0") {
                throw DecodingError.invalidStringLength(offset: start)
            }
            position += 1 // ':'
            guard length <= bytes.count - position else { throw DecodingError.unexpectedEnd }
            let data = Data(bytes[position..<(position + length)])
            position += length
            return data
        }
    }
}

extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

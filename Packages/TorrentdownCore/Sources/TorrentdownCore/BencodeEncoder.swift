import Foundation

public enum BencodeEncoder {
    /// Canonical encoding (dictionary keys sorted as raw bytes).
    public static func encode(_ value: BencodeValue) -> Data {
        var out = Data()
        write(value, into: &out)
        return out
    }

    private static func write(_ value: BencodeValue, into out: inout Data) {
        switch value {
        case .integer(let i):
            out.append(contentsOf: Array("i\(i)e".utf8))
        case .bytes(let d):
            out.append(contentsOf: Array("\(d.count):".utf8))
            out.append(d)
        case .list(let items):
            out.append(UInt8(ascii: "l"))
            for item in items { write(item, into: &out) }
            out.append(UInt8(ascii: "e"))
        case .dictionary(let dict):
            out.append(UInt8(ascii: "d"))
            for key in dict.keys.sorted(by: { $0.lexicographicallyPrecedes($1) }) {
                write(.bytes(key), into: &out)
                write(dict[key]!, into: &out)
            }
            out.append(UInt8(ascii: "e"))
        }
    }
}

public extension BencodeValue {
    static func string(_ s: String) -> BencodeValue { .bytes(Data(s.utf8)) }

    static func dict(_ pairs: [String: BencodeValue]) -> BencodeValue {
        var d: [Data: BencodeValue] = [:]
        for (k, v) in pairs { d[Data(k.utf8)] = v }
        return .dictionary(d)
    }
}

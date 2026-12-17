import Foundation

/// Reads only the public server_name extension of a TLS ClientHello. The original
/// bytes, certificate verification and all subsequent TLS records stay end-to-end.
enum ServerName {
    static func read(_ record: Data) -> String? {
        let bytes = Array(record.prefix(16389))
        var pos = 0
        var end = bytes.count
        func take(_ n: Int) -> Int? {
            guard n >= 0, pos + n <= end else { return nil }
            defer { pos += n }
            return bytes[pos..<(pos+n)].reduce(0) { $0 << 8 | Int($1) }
        }
        func skip(_ n: Int?) -> Bool {
            guard let n, n >= 0, pos + n <= end else { return false }
            pos += n
            return true
        }
        func limit(_ n: Int?) -> Bool {
            guard let n, pos+n <= end else { return false }
            end = pos+n
            return true
        }
        guard take(1) == 22, take(1) == 3, skip(1), limit(take(2)), take(1) == 1,
              limit(take(3)), skip(34), skip(take(1)), skip(take(2)), skip(take(1)),
              limit(take(2)) else { return nil }
        while pos < end {
            guard let kind = take(2), let size = take(2) else { return nil }
            if kind != 0 { guard skip(size) else { return nil }; continue }
            guard limit(size), limit(take(2)), take(1) == 0, let length = take(2),
                  length <= 253, limit(length),
                  let raw = String(bytes:bytes[pos..<end],encoding:.ascii) else { return nil }
            let name = raw.lowercased()
            let labels = name.split(separator:".",omittingEmptySubsequences:false)
            guard labels.count > 1, !["localhost","local","internal","lan","home","arpa"].contains(labels.last!),
                  labels.last!.contains(where: { $0.isLetter }),
                  labels.allSatisfy({ !$0.isEmpty && $0.count <= 63 && $0.first != "-" && $0.last != "-" &&
                    $0.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" }) }) else { return nil }
            return name
        }
        return nil
    }
}

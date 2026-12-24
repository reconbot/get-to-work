import Foundation

/// Reads files out of a .zip, which Foundation can't: https://pkware.cachefly.net/webdocs/casestudies/APPNOTE.TXT
struct Zip {
    enum ZipError: Error { case malformed, missing(String) }

    private let data: Data
    /// Raw DEFLATE, passed in because only Apple's Foundation has it.
    private let inflate: (Data) throws -> Data
    private var entries: [String: (method: Int, size: Int, header: Int)] = [:]

    init(_ data: Data, inflate: @escaping (Data) throws -> Data) throws {
        self.data = Data(data)  // so indices start at zero
        self.inflate = inflate
        let end = Data([0x50, 0x4B, 0x05, 0x06])
        guard let directoryEnd = self.data.range(of: end, options: .backwards)?.lowerBound else { throw ZipError.malformed }
        var position = try integer(at: directoryEnd + 16, bytes: 4)
        for _ in 0..<(try integer(at: directoryEnd + 10, bytes: 2)) {
            guard try integer(at: position, bytes: 4) == 0x0201_4B50 else { throw ZipError.malformed }
            let nameLength = try integer(at: position + 28, bytes: 2)
            let name = String(decoding: try slice(position + 46, nameLength), as: UTF8.self)
            entries[name] = (try integer(at: position + 10, bytes: 2), try integer(at: position + 20, bytes: 4),
                             try integer(at: position + 42, bytes: 4))
            position += 46 + nameLength + (try integer(at: position + 30, bytes: 2)) + (try integer(at: position + 32, bytes: 2))
        }
    }

    func file(_ name: String) throws -> Data {
        guard let entry = entries[name] else { throw ZipError.missing(name) }
        // The local header's name and extra lengths can differ from the directory's.
        let start = entry.header + 30 + (try integer(at: entry.header + 26, bytes: 2)) + (try integer(at: entry.header + 28, bytes: 2))
        let body = try slice(start, entry.size)
        switch entry.method {
        case 0: return body
        case 8: return try inflate(body)
        default: throw ZipError.malformed
        }
    }

    private func slice(_ start: Int, _ count: Int) throws -> Data {
        guard start >= 0, count >= 0, start + count <= data.count else { throw ZipError.malformed }
        return data[start..<start + count]
    }

    private func integer(at start: Int, bytes: Int) throws -> Int {
        try slice(start, bytes).reversed().reduce(0) { $0 << 8 | Int($1) }
    }
}

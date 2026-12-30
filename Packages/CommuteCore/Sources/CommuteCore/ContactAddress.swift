import Foundation

/// One address of someone in your contacts. Where it is, only Apple Maps can say.
public struct ContactAddress: Sendable, Hashable {
    public let contact: String
    /// "home" or "work", or what you called it. It can be empty.
    let label: String
    /// On one line.
    public let address: String

    /// Nil without a name or an address.
    public init?(contact: String, label: String, address: String) {
        self.contact = contact.trimmingCharacters(in: .whitespacesAndNewlines)
        self.label = label.trimmingCharacters(in: .whitespacesAndNewlines)
        self.address = address.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: ", ")
        if self.contact.isEmpty || self.address.isEmpty { return nil }
    }

    /// "Work: 2 Main St, Beacon NY".
    public var detail: String { label.isEmpty ? address : "\(label.prefix(1).uppercased())\(label.dropFirst()): \(address)" }
}

extension [ContactAddress] {
    /// More would push the places and addresses off the screen.
    private static var mostContacts: Int { 5 }

    /// The first few contacts with all their addresses, those whose name starts with `words` before the others.
    public func best(for words: String) -> [ContactAddress] {
        let words = words.trimmingCharacters(in: .whitespaces)
        func startsWithIt(_ name: String) -> Bool { name.range(of: words, options: [.caseInsensitive, .diacriticInsensitive, .anchored]) != nil }
        let names = Set(map(\.contact)).sorted { one, other in
            let (first, second) = (startsWithIt(one), startsWithIt(other))
            if first != second { return first }
            let order = one.caseInsensitiveCompare(other)
            return order == .orderedSame ? one < other : order == .orderedAscending
        }
        return names.prefix(Self.mostContacts).flatMap { name in
            var seen: Set<String> = []
            return filter { $0.contact == name && seen.insert($0.address).inserted }
        }
    }
}

import CommuteCore
import Testing

@Suite struct ContactAddressTests {
    private func address(_ contact: String, _ label: String = "home", _ address: String = "2 Main St") throws -> ContactAddress {
        try #require(ContactAddress(contact: contact, label: label, address: address))
    }

    @Test func anAddressReadsOnOneLine() throws {
        let found = try address("Library", "work", "2 Main St\n Beacon NY 12508\n\nUnited States\n")
        #expect(found.address == "2 Main St, Beacon NY 12508, United States")
        #expect(found.detail == "Work: 2 Main St, Beacon NY 12508, United States")
    }

    @Test func oneWithNoLabelIsOnlyTheAddress() throws {
        #expect(try address("Library", "").detail == "2 Main St")
    }

    @Test func whatHasNoNameOrAddressIsLeftOut() {
        #expect(ContactAddress(contact: "Library", label: "home", address: " \n ") == nil)
        #expect(ContactAddress(contact: " ", label: "home", address: "2 Main St") == nil)
    }

    @Test func aNameThatStartsWithTheWordsComesFirst() throws {
        let found = try [address("Sam Baker"), address("Carl Banks"), address("bakery"), address("Bakers' Union")]
        #expect(found.best(for: "BAK ").map(\.contact) == ["Bakers' Union", "bakery", "Carl Banks", "Sam Baker"])
    }

    @Test func aContactKeepsAllItsAddressesInTheirOrder() throws {
        let work = try address("Library", "work", "9 Main St"), home = try address("Library"), again = try address("Library", "other")
        #expect([work, home, again].best(for: "lib") == [work, home])
    }

    @Test func onlyTheFirstFewContactsAreListed() throws {
        let found = try ["F", "E", "D", "C", "B", "A"].flatMap { [try address($0), try address($0, "work", "9 Main St")] }
        #expect(found.best(for: "").map(\.contact) == ["A", "A", "B", "B", "C", "C", "D", "D", "E", "E"])
    }
}

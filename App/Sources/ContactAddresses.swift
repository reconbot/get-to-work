import Contacts
import ContactsUI
import UIKit

/// Apple's contact picker, for one address. It runs outside the app, so it needs no permission.
@MainActor
final class ContactAddresses: NSObject {
    private var picked: ((String) -> Void)?

    /// Shown over whatever is in front. An open search field counts as a presented screen, and the
    /// view beneath one can't present anything: UIKit ignores it without an error.
    func pick(_ picked: @escaping (String) -> Void) {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard var front = scenes.compactMap(\.keyWindow).first?.rootViewController else { return }
        while let next = front.presentedViewController, !next.isBeingDismissed { front = next }
        guard !(front is CNContactPickerViewController) else { return }

        self.picked = picked
        let picker = CNContactPickerViewController()
        picker.delegate = self
        picker.displayedPropertyKeys = [CNContactPostalAddressesKey]
        picker.predicateForEnablingContact = NSPredicate(format: "postalAddresses.@count > 0")
        // Opens the contact, to choose between its addresses.
        picker.predicateForSelectionOfContact = NSPredicate(value: false)
        Debug.note("contacts", "opening over \(type(of: front))")
        front.present(picker, animated: true)
    }
}

extension ContactAddresses: @preconcurrency CNContactPickerDelegate {
    func contactPicker(_ picker: CNContactPickerViewController, didSelect property: CNContactProperty) {
        guard let address = property.value as? CNPostalAddress else { return Debug.note("contacts", "picked something that isn't an address") }
        Debug.note("contacts", "picked an address")
        picked?(CNPostalAddressFormatter.string(from: address, style: .mailingAddress).replacingOccurrences(of: "\n", with: ", "))
    }
}

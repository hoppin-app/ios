//
//  ContactImportView.swift
//  HopChat-1
//
//  Importing a contact from the system address book with
//  `CNContactPickerViewController`, which runs out of process: the app never
//  gains access to the address book and **no Contacts permission is requested**.
//  We deliberately never touch `CNContactStore`.
//

import SwiftUI
import ContactsUI
import os

// MARK: - Picked contact

nonisolated struct ImportedContact: Identifiable, Hashable {
    let id = UUID()
    let name: String
    /// Raw numbers as written in the address book, de-duplicated.
    let numbers: [String]
}

// MARK: - Picker

extension View {
    /// Shows the system contact picker while `isPresented` is true.
    /// `onPick` receives `nil` when the user cancels.
    ///
    /// The picker is presented by UIKit, not placed inside a SwiftUI sheet:
    /// embedded in a sheet it ignores its delegate's selection and opens the
    /// contact's card instead, so nothing can be imported.
    func contactPicker(isPresented: Binding<Bool>,
                       onPick: @escaping (ImportedContact?) -> Void) -> some View {
        background(ContactPickerPresenter(isPresented: isPresented, onPick: onPick)
                    .allowsHitTesting(false))
    }
}

/// An invisible view controller that presents `CNContactPickerViewController`.
private struct ContactPickerPresenter: UIViewControllerRepresentable {

    @Binding var isPresented: Bool
    let onPick: (ImportedContact?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIViewController(context: Context) -> UIViewController { UIViewController() }

    func updateUIViewController(_ host: UIViewController, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        guard isPresented, !coordinator.isShowing, host.presentedViewController == nil else { return }

        let picker = CNContactPickerViewController()
        picker.delegate = coordinator
        // Only people we could actually message.
        picker.predicateForEnablingContact = NSPredicate(format: "phoneNumbers.@count > 0")
        coordinator.isShowing = true
        // Wait a turn so the host is in the window before presenting from it.
        DispatchQueue.main.async {
            guard host.view.window != nil else {
                coordinator.isShowing = false
                coordinator.parent?.isPresented = false
                return
            }
            host.present(picker, animated: true)
        }
    }

    final class Coordinator: NSObject, CNContactPickerDelegate {
        var parent: ContactPickerPresenter?
        var isShowing = false

        /// Closes the picker, and reports back only once it is gone, so the
        /// caller can present its next sheet straight away.
        private func finish(_ picker: CNContactPickerViewController, with contact: ImportedContact?) {
            guard isShowing else { return }
            isShowing = false
            let report = { [weak self] in
                self?.parent?.isPresented = false
                self?.parent?.onPick(contact)
            }
            if let presenter = picker.presentingViewController {
                presenter.dismiss(animated: true, completion: report)
            } else {
                report()
            }
        }

        nonisolated func contactPicker(_ picker: CNContactPickerViewController,
                                       didSelect contact: CNContact) {
            MainActor.assumeIsolated {
                var seen = Set<String>()
                var numbers: [String] = []
                for value in contact.phoneNumbers {
                    let raw = value.value.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !raw.isEmpty else { continue }
                    // De-duplicate on the normalized form so "+351 912…" and
                    // "912…" are not offered twice.
                    let key = PhoneNumber.normalize(raw) ?? raw
                    if seen.insert(key).inserted { numbers.append(raw) }
                }
                let name = CNContactFormatter.string(from: contact, style: .fullName) ?? ""
                Log.ui.debug("contact picker returned \(numbers.count, privacy: .public) number(s)")
                finish(picker, with: ImportedContact(name: name, numbers: numbers))
            }
        }

        nonisolated func contactPickerDidCancel(_ picker: CNContactPickerViewController) {
            MainActor.assumeIsolated { finish(picker, with: nil) }
        }
    }
}

// MARK: - Number chooser

/// Shown when the imported contact has more than one phone number.
struct ContactNumberChooser: View {

    let contact: ImportedContact
    /// `nil` when the user backs out.
    let onChoose: (String?) -> Void

    /// Their name on two lines, as on their card; without one, the question.
    private var title: String {
        contact.name.isEmpty ? String(localized: "Choose a number") : contact.name
    }

    var body: some View {
        NavigationStack {
            CardPage(title, subtitle: Text("Pick the number this person uses on hoppin.")) { revealed in
                VStack(spacing: 10) {
                    ForEach(contact.numbers, id: \.self) { number in
                        tile(number)
                    }
                }
                .rise(1, revealed)
            } accessory: {
                HeroAvatar(name: contact.name)
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { onChoose(nil) }
                }
            }
        }
    }

    private func tile(_ number: String) -> some View {
        Button {
            onChoose(number)
        } label: {
            HStack(spacing: 8) {
                CardRowLabel(Text(verbatim: number), subtitle: normalized(number), symbol: "phone")
                Spacer(minLength: 8)
                CardChevron()
            }
            .cardRow()
            .padding(.vertical, 4)
            .cardSurface(cornerRadius: 22, interactive: true)
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }

    /// The full number, when the address book has it written another way.
    private func normalized(_ number: String) -> Text? {
        guard let full = PhoneNumber.normalize(number), full != number else { return nil }
        return Text(verbatim: full)
    }
}

//
//  PhoneBook.swift
//  HopChat-1
//
//  Created by Rodrigo Loução on 22/12/2026.
//

import Contacts

nonisolated enum PhoneBook {
    
    static var canRead: Bool {
        switch CNContactStore.authorizationStatus(for: .contacts){
        case .authorized, .limited: return true
        default: return false
        }
    }
    
    static var canAsk: Bool {
        CNContactStore.authorizationStatus(for: .contacts) == .notDetermined
    }
    
    static func ask() async -> Bool {
        (try? await CNContactStore().requestAccess(for: .contacts)) ?? false
    }
    
    static func name(for phone: String) -> String? {
        guard canRead else { return nil }
        
        let predicate = CNContact.predicateForContacts(matching: CNPhoneNumber(stringValue: phone))
        let keys: [CNKeyDescriptor] = [CNContactFormatter.descriptorForRequiredKeys(for: .fullName), CNContactPhoneNumbersKey as CNKeyDescriptor,]
        let found = ( try? CNContactStore().unifiedContacts(matching: predicate, keysToFetch: keys)) ?? []
        
        let match = found.first { contact in contact.phoneNumbers.contains {
            PhoneNumber.normalize($0.value.stringValue) == phone}
        }
        guard let match else { return nil }
        return CNContactFormatter.string(from: match, style: .fullName)
    }
}


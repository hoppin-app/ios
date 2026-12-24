//
//  DemoModeTests.swift
//  HopChat-1Tests
//
//  The made-up chats App Review signs in to. Two things must hold: nobody
//  else ever sees them, and they work with nothing leaving the phone.
//

import CryptoKit
import Foundation
import Testing
@testable import HopChat_1

@MainActor
@Suite("App Review demo")
struct DemoModeTests {

    private let maya = "+447700900101"

    private func seeded(_ phone: String) async throws -> ServiceHarness {
        let harness = try await ServiceHarness.offline(phone: phone, serverKey: .init())
        DemoContent.seedIfNeeded(store: harness.store, trust: harness.trust, me: phone)
        return harness
    }

    @Test("any other number gets nothing")
    func ordinaryNumber() async throws {
        let harness = try await seeded("+351910000001")
        #expect(harness.store.contacts.isEmpty)
        #expect(harness.store.groups.isEmpty)
        #expect(!DemoContent.isDemo(maya, me: harness.phone))
        #expect(!harness.service.isEncryptionReady(for: maya))
    }

    @Test("the review number gets people, a group and safety numbers, once")
    func reviewNumber() async throws {
        let harness = try await seeded(AppConfig.reviewPhone)
        #expect(harness.store.contacts.count == 6)
        #expect(harness.store.groups.count == 1)
        #expect(harness.trust.pinnedSigningKey(for: maya) != nil)
        #expect(harness.service.isEncryptionReady(for: maya))

        // Opening the app again keeps what the reviewer changed.
        harness.store.deleteConversation(maya)
        DemoContent.seedIfNeeded(store: harness.store, trust: harness.trust, me: harness.phone)
        #expect(harness.store.thread(maya).isEmpty)
    }

    /// The harness has no server, so an answer proves nothing was sent.
    @Test("a message is read and answered, in a chat and in a group")
    func answers() async throws {
        let harness = try await seeded(AppConfig.reviewPhone)
        let group = try #require(harness.store.groups.first)
        for chat in [maya, ConversationStore.conversationID(group: group.id)] {
            let before = harness.store.thread(chat).count
            await harness.service.sendText("Hello", to: chat)
            #expect(await waitUntil { harness.store.thread(chat).count == before + 2 })

            let last = Array(harness.store.thread(chat).suffix(2))
            #expect(last.first?.body == "Hello")
            #expect(last.first?.status == .read)
            #expect(last.last?.isFromMe == false)
        }
    }
}

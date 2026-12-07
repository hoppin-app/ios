import Testing
import Foundation
import CryptoKit
@testable import HopChat_1

@MainActor
@Suite("Push registration")
struct PushRegistrationTests {
    @Test("an unchanged token is re-registered and not stored locally")
    func reRegistersToken() async throws {
        let harness = try await ServiceHarness.offline(phone: "+351910000101",
                                                       serverKey: Curve25519.Signing.PrivateKey())
        let suite = "hoppin.tests.push.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("old-token|old-phone", forKey: "hoppin.push.registered")
        var sent: [String] = []
        let registration = PushRegistration(defaults: defaults, service: harness.service,
                                            authorization: { true },
                                            registerToken: { token, _ in
                                                sent.append(token)
                                                return true
                                            })
        let token = Data([1, 2, 3])
        registration.didRegister(deviceToken: token)
        #expect(await waitUntil(timeout: 2) { sent.count == 1 })
        registration.didRegister(deviceToken: token)
        #expect(await waitUntil(timeout: 2) { sent.count == 2 })
        #expect(sent == ["010203", "010203"])
        #expect(defaults.object(forKey: "hoppin.push.registered") is Bool)
    }

    @Test("a new token arriving during registration is not lost")
    func registersChangedToken() async throws {
        let harness = try await ServiceHarness.offline(phone: "+351910000102",
                                                       serverKey: Curve25519.Signing.PrivateKey())
        let suite = "hoppin.tests.push.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var sent: [String] = []
        var first: CheckedContinuation<Bool, Never>?
        let registration = PushRegistration(defaults: defaults, service: harness.service,
                                            authorization: { true },
                                            registerToken: { token, _ in
                                                sent.append(token)
                                                if sent.count == 1 {
                                                    return await withCheckedContinuation { first = $0 }
                                                }
                                                return true
                                            })
        registration.didRegister(deviceToken: Data([1]))
        #expect(await waitUntil(timeout: 2) { first != nil })
        registration.didRegister(deviceToken: Data([2]))
        first?.resume(returning: true)
        #expect(await waitUntil(timeout: 2) { sent.count == 2 })
        #expect(sent == ["01", "02"])
    }

    @Test("a failed relay registration can recover with the same token")
    func retriesFailedRegistration() async throws {
        let harness = try await ServiceHarness.offline(phone: "+351910000103",
                                                       serverKey: Curve25519.Signing.PrivateKey())
        let suite = "hoppin.tests.push.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var attempts = 0
        let registration = PushRegistration(defaults: defaults, service: harness.service,
                                            authorization: { true },
                                            registerToken: { _, _ in
                                                attempts += 1
                                                return attempts > 1
                                            })
        registration.didRegister(deviceToken: Data([1]))
        #expect(await waitUntil(timeout: 2) { registration.registrationFailed })
        registration.didRegister(deviceToken: Data([1]))
        #expect(await waitUntil(timeout: 2) { attempts == 2 && !registration.registrationFailed })
        #expect(registration.isRegisteredWithRelay)
    }
}

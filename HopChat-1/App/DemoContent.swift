//
//  DemoContent.swift
//  HopChat-1
//
//  Made-up contacts and chats, for two uses:
//
//  1. App Review. Apple asks for an account with chats in it (guideline
//     2.1), so signing in with the review number (`AppConfig.reviewPhone`)
//     fills the app once, and these people answer on their own
//     (`KademliaService.answerAsDemo`). The App Review notes say so. No other
//     number ever sees this, and only Apple has the review number's code.
//  2. Screenshots. A DEBUG build launched with `-hoppinDemo` shows the App
//     Store set, or the website's single chat with Alex with
//     `-hoppinDemoScene web`, rebuilt on every launch.
//     scripts/capture_screenshots.sh drives both.
//
//  The numbers are in Ofcom's drama range (+44 7700 900xxx), so none of them
//  is a real person. Their keys are made up too, and nothing written to them
//  leaves the phone.
//

import CryptoKit
import Foundation

@MainActor
enum DemoContent {

    /// Launched for screenshots. Never in a Release build.
    static var isScreenshotRun: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("-hoppinDemo")
        #else
        false
        #endif
    }

    /// Whether `phone` is one of the made-up people, for whoever is signed in
    /// as `me`. Always false outside App Review and screenshots.
    static func isDemo(_ phone: String, me: String) -> Bool {
        (me == AppConfig.reviewPhone || isScreenshotRun) && people.contains(phone)
    }

    private static let maya  = "+447700900101"
    private static let tom   = "+447700900102"
    private static let ines  = "+447700900103"
    private static let sam   = "+447700900104"
    private static let priya = "+447700900105"
    private static let alex  = "+447700900106"
    private static let siteAlex = "+447700900107"
    private static let people: Set = [maya, tom, ines, sam, priya, alex, siteAlex]
    private static let groupID = "demo-group-lisbon"

    /// Maya is "on the same Wi-Fi", so her chat reads as a live direct link.
    /// On the website, Alex was around a moment ago. Nil: work it out as usual.
    static func presence(for phone: String, me: String) -> PresenceStatus? {
        guard isDemo(phone, me: me) else { return nil }
        if phone == maya { return .online }
        guard isScreenshotRun else { return nil }
        return phone == siteAlex ? .recently : .offline
    }

    /// The road a message to one of them is shown to take.
    static func route(to phone: String) -> MessageRoute { phone == maya ? .direct : .relay }

    /// A certificate with a made-up key, so there is a safety number to show.
    /// Unsigned, so it is worth nothing to the code that checks real ones.
    static func certificate(for phone: String) -> IdentityCertificate {
        func key(_ use: String) -> String {
            Data(SHA256.hash(data: Data("hoppin-demo-\(use)-\(phone)".utf8))).base64EncodedString()
        }
        return IdentityCertificate(phone: phone, signingKey: key("signing"), agreementKey: key("agreement"),
                                   issuedAt: 1_790_000_000, expiresAt: 4_102_444_800,
                                   serial: "demo", sig: "")
    }

    /// What they write back, in turn: each answer points at something to try.
    static func answer(to kind: MessageKind, turn: Int) -> String {
        switch kind {
        case .image: return "Got your photo 👍"
        case .audio: return "Got your voice message 👍"
        case .text, .system: break
        }
        let answers = [
            "Got it! I'm a demo contact, so this answer is automatic 🙂",
            "Try the + for a photo, or the microphone for a voice message.",
            "Hold a message to reply, copy or delete it.",
            "Tap my name at the top for our safety number, Block and Report.",
        ]
        return answers[max(turn - 1, 0) % answers.count]
    }

    /// Fills the app once the account exists, so `me` is the signed-in number.
    /// Screenshots start over on every launch; the reviewer's chats are kept.
    static func seedIfNeeded(store: ConversationStore, trust: TrustStore, me: String) {
        let isReview = me == AppConfig.reviewPhone && !store.contacts.contains { people.contains($0.phone) }
        guard !me.isEmpty, isReview || isScreenshotRun else { return }

        for phone in people { trust.evaluate(certificate(for: phone)) }

        // Relay time, like every real message: a reviewer's iPad has had its
        // clock 16 days ahead, and the chats must still sort before new ones.
        let now = ServerClock.now()
        // In screenshots, times count back from 09:41 today, the status-bar time.
        let anchor = isScreenshotRun
            ? Calendar.current.date(bySettingHour: 9, minute: 41, second: 0, of: now) ?? now
            : now
        func ago(_ minutes: Double) -> Date { anchor.addingTimeInterval(-minutes * 60) }

        #if DEBUG
        if isScreenshotRun, UserDefaults.standard.string(forKey: "hoppinDemoScene") == "web" {
            seedWebsite(store: store, me: me, now: now, ago: ago)
            return
        }
        #endif

        for (phone, name, days) in [(maya, "Maya Thompson", 40.0), (tom, "Tom Brennan", 30),
                                    (ines, "Inês Duarte", 25), (sam, "Sam Okafor", 20),
                                    (priya, "Priya Nair", 12), (alex, "Alex Moreau", 6)] {
            store.addContact(Contact(phone: phone, name: name,
                                     addedAt: now.addingTimeInterval(-days * 86_400)))
        }

        store.upsertGroup(ChatGroup(id: groupID, name: "Lisbon trip 🇵🇹",
                                    members: [me, maya, tom, ines],
                                    admins: [me],
                                    createdAt: now.addingTimeInterval(-9 * 86_400)))

        // Rebuilt from nothing, so edits to the script below always show.
        let lisbon = ConversationStore.conversationID(group: groupID)
        for conversationID in [maya, tom, ines, sam, priya, alex, lisbon] {
            store.deleteConversation(conversationID)
        }

        var n = 0
        func add(_ conversationID: String, from sender: String?, _ body: String,
                 _ minutesAgo: Double, route: MessageRoute = .relay,
                 status: MessageStatus = .read, unread: Bool = false) {
            n += 1
            let mine = sender == nil
            store.appendMessage(StoredMessage(
                id: "demo-\(n)",
                conversationID: conversationID,
                fromPhone: sender ?? me,
                toPhone: mine ? conversationID : me,
                body: body,
                timestamp: ago(minutesAgo),
                status: mine ? status : .read,
                isFromMe: mine,
                isRead: !unread,
                route: route))
        }

        // Same Wi-Fi: every message went phone to phone.
        add(maya, from: maya, "Are you at the café already?", 14, route: .direct)
        add(maya, from: nil, "Just sat down, table by the window", 13, route: .direct)
        add(maya, from: maya, "Perfect, 5 min ☕️", 12, route: .direct)
        add(maya, from: nil, "Flat white for you?", 11, route: .direct)
        add(maya, from: maya, "Yes please! Oat milk 🙏", 10, route: .direct)
        add(maya, from: nil, "Ordered. This came straight from my phone to yours — no server in between", 9, route: .direct)

        // No signal at all: hop by hop over Bluetooth. Delivered, so nothing
        // waits to be re-sent through the relay.
        add(tom, from: tom, "Zero signal up here 🏔️", 95, route: .mesh)
        add(tom, from: nil, "Same. Still getting your messages though", 93, route: .mesh, status: .delivered)
        add(tom, from: tom, "Bluetooth through the other phones on the trail apparently", 91, route: .mesh)
        add(tom, from: nil, "Meet at the hut at 3?", 90, route: .mesh, status: .delivered)
        add(tom, from: tom, "Deal. I'll bring the stove 🔥", 88, route: .mesh)

        add(lisbon, from: ines, "Flights booked! Landing Friday 10:40 ✈️", 180)
        add(lisbon, from: maya, "Amazing 🎉 who's sorting the flat?", 175)
        add(lisbon, from: nil, "Me — sending options tonight", 170)
        add(lisbon, from: tom, "Somewhere near Alfama please", 160)
        add(lisbon, from: ines, "And we're doing pastéis de nata on day one, non-negotiable", 150)
        add(lisbon, from: nil, "Obviously 😄", 148)

        add(sam, from: nil, "Good luck with the presentation today", 300)
        add(sam, from: sam, "Thanks! Went really well 🙌", 40, unread: true)
        add(sam, from: sam, "Drinks on Friday to celebrate?", 39, unread: true)

        add(priya, from: priya, "Here's the recipe I promised", 1_500)
        add(priya, from: nil, "You're the best, trying it this weekend", 1_490, status: .read)

        add(alex, from: nil, "Happy birthday!! 🎂", 4_400)
        add(alex, from: alex, "Thank you 😊", 4_380)
    }

    #if DEBUG
    /// The website's story: Alex asks how a feature is going, then dinner.
    /// The last line is the one the site's notification mock shows arriving
    /// (Journey.tsx), so the two change together.
    private static func seedWebsite(store: ConversationStore, me: String, now: Date, ago: (Double) -> Date) {
        store.addContact(Contact(phone: siteAlex, name: "Alex", addedAt: now.addingTimeInterval(-30 * 86_400)))
        store.deleteConversation(siteAlex)
        let lines: [(fromAlex: Bool, body: String, minutesAgo: Double)] = [
            (true, "How is the new feature coming along?", 24),
            (false, "Great! It has given me some headaches, but it's coming along fine!", 22),
            (true, "Ha, the race condition again?", 20),
            (false, "Fixed that one. Now it only breaks on a real phone, never in the simulator 🙃", 18),
            (false, "Do you want to grab dinner after work some time soon?", 17),
            (true, "Thursday? Bring the stack trace 😄", 2),
        ]
        for (i, line) in lines.enumerated() {
            store.appendMessage(StoredMessage(
                id: "demo-web-\(i)",
                conversationID: siteAlex,
                fromPhone: line.fromAlex ? siteAlex : me,
                toPhone: line.fromAlex ? me : siteAlex,
                body: line.body,
                timestamp: ago(line.minutesAgo),
                status: .read,
                isFromMe: !line.fromAlex,
                isRead: true,
                route: .relay))
        }
    }
    #endif
}

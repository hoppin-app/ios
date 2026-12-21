//
//  AwareRoute.swift
//  HopChat-1
//
//  Wi-Fi Aware as a road between paired iPhones (iOS 26+). It carries the
//  same signed `WireMessage`s as the local network and knows nothing about
//  identity or encryption: `KademliaService` verifies every frame exactly as
//  it verifies one from the LAN, and a link only counts as "to +351…" once
//  that phone's signed hello came over it.
//
//  • Listens for paired phones while hoppin runs.
//  • Dials a paired phone only on request (a chat with it is open), and
//    keeps redialling until hung up, so a dropped link comes back by itself.
//  • Realtime mode: the link exists only while someone is chatting, so it
//    trades battery for speed.
//

import Foundation
import Network
import WiFiAware
import os

/// One frame on a link: a `WireMessage` as JSON (at most 1 MB, like the LAN),
/// and whether it answers an earlier request with the same txID.
nonisolated struct AwareFrame: Codable, Sendable {
    let isReply: Bool
    let wire: Data
}

@available(iOS 26, *)
typealias AwareWireProtocol = Coder<AwareFrame, AwareFrame, NetworkPropertyListCoder>

@available(iOS 26, *)
@MainActor
final class AwareRoute {

    /// This iPhone can use Wi-Fi Aware at all.
    static var isSupported: Bool {
        WACapabilities.supportedFeatures.contains(.wifiAware)
    }

    /// Answers a request that arrived on a link. Returning nil sends nothing.
    var onRequest: ((WireMessage, LinkID) async -> WireMessage?)?
    /// A link opened: say hello on it, so it learns whose phone it reaches.
    var onLinkOpened: ((LinkID) -> Void)?

    typealias LinkID = UUID

    private final class Link {
        let connection: NetworkConnection<AwareWireProtocol>
        let device: WAPairedDevice.ID?
        /// We dialled it (rather than accepted it), so we hang it up.
        let dialled: Bool
        /// Set once the other phone's signed hello verified.
        var phone: String?
        var reader: Task<Void, Never>?
        var waiting: [String: CheckedContinuation<WireMessage?, Never>] = [:]

        init(connection: NetworkConnection<AwareWireProtocol>, device: WAPairedDevice.ID?, dialled: Bool) {
            self.connection = connection
            self.device = device
            self.dialled = dialled
        }

        /// Hands `reply` to whoever waits for `txID`. False when nobody did.
        @discardableResult
        func resolve(_ txID: String, with reply: WireMessage?) -> Bool {
            guard let continuation = waiting.removeValue(forKey: txID) else { return false }
            continuation.resume(returning: reply)
            return true
        }

        func failAll() {
            for (_, continuation) in waiting { continuation.resume(returning: nil) }
            waiting.removeAll()
        }
    }

    private var links: [LinkID: Link] = [:]
    private var listenTask: Task<Void, Never>?
    private var dialTasks: [WAPairedDevice.ID: Task<Void, Never>] = [:]

    // MARK: - Lifecycle

    /// Accepts paired phones until `stop()`. Restarts itself if the listener
    /// fails (Wi-Fi turned off, app came back from the background…).
    func start() {
        guard listenTask == nil, Self.isSupported else { return }
        listenTask = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    let listener = try NetworkListener(
                        for: .wifiAware(.connecting(to: .pocService,
                                                    from: .allPairedDevices,
                                                    datapath: .realtime)),
                        using: Self.parameters()
                    )
                    try await listener.run { connection in
                        let device = await Self.device(of: connection)
                        await self?.use(connection, device: device, dialled: false)
                    }
                } catch is CancellationError {
                    return
                } catch {
                    Log.net.debug("Wi-Fi Aware listener stopped: \(String(describing: error), privacy: .public)")
                }
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    func stop() {
        listenTask?.cancel()
        listenTask = nil
        for (_, task) in dialTasks { task.cancel() }
        dialTasks.removeAll()
        for (_, link) in links { close(link) }
        links.removeAll()
    }

    // MARK: - Dialling

    /// Keeps a link to `device` up — browsing until it's in range, and again
    /// after every drop — until `hangUp(device)`.
    func dial(_ device: WAPairedDevice.ID) {
        guard Self.isSupported, dialTasks[device] == nil else { return }
        dialTasks[device] = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    guard let paired = try await WAPairedDevice.allDevices.current()?[device] else {
                        return   // unpaired in Settings
                    }
                    let browser = NetworkBrowser(
                        for: .wifiAware(.connecting(to: .selected([paired]), from: .pocService))
                    )
                    let endpoint = try await browser.run { found in
                        if let first = found.first { return .finish(first) }
                        return .continue
                    }
                    let connection = NetworkConnection(to: endpoint, using: Self.parameters())
                    await self?.use(connection, device: device, dialled: true)
                } catch is CancellationError {
                    return
                } catch {
                    Log.net.debug("Wi-Fi Aware dial failed: \(String(describing: error), privacy: .public)")
                }
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    /// Stops keeping a link to `device`. A link the other phone dialled stays:
    /// it's theirs to hang up.
    func hangUp(_ device: WAPairedDevice.ID) {
        dialTasks.removeValue(forKey: device)?.cancel()
        for (id, link) in links where link.dialled && link.device == device {
            drop(id)
        }
    }

    func isDialling(_ device: WAPairedDevice.ID) -> Bool {
        dialTasks[device] != nil
    }

    // MARK: - Links and phones

    /// Records that `link` reaches `phone`, after its signed hello verified.
    func bind(_ link: LinkID, to phone: String) {
        links[link]?.phone = phone
    }

    func device(of link: LinkID) -> WAPairedDevice.ID? {
        links[link]?.device
    }

    func phone(of link: LinkID) -> String? {
        links[link]?.phone
    }

    /// A verified, open link to `phone`, if there is one.
    func link(to phone: String) -> LinkID? {
        links.first(where: { $0.value.phone == phone })?.key
    }

    // MARK: - Requests

    /// Sends `message` and waits for the reply with the same txID. A timeout
    /// drops the link: the next dial makes a fresh one.
    func request(_ message: WireMessage, on id: LinkID, timeout: Duration = .seconds(3)) async -> WireMessage? {
        guard let link = links[id],
              let data = try? message.encodedJSON(),
              data.count <= WireFrame.maxFrameBytes else { return nil }
        let txID = message.txID
        return await withCheckedContinuation { continuation in
            link.waiting[txID] = continuation
            Task {
                do {
                    try await link.connection.send(AwareFrame(isReply: false, wire: data))
                } catch {
                    link.resolve(txID, with: nil)
                    self.drop(id)
                }
            }
            Task {
                try? await Task.sleep(for: timeout)
                if link.resolve(txID, with: nil) {
                    Log.net.debug("Wi-Fi Aware request timed out, dropping the link")
                    self.drop(id)
                }
            }
        }
    }

    // MARK: - Private

    /// Which paired iPhone an accepted connection came from, when the system
    /// says. Only a hint for redialling later: identity is the signed hello.
    nonisolated private static func device(of connection: NetworkConnection<AwareWireProtocol>) async -> WAPairedDevice.ID? {
        if let path = try? await connection.currentPath?.wifiAware {
            return path.endpoint.device.id
        }
        if #available(iOS 26.4, *) {
            return connection.remoteEndpoint?.wifiAware?.device.id
        }
        return nil
    }

    private static func parameters() -> NWParametersBuilder<AwareWireProtocol> {
        NWParametersBuilder.parameters {
            AwareWireProtocol(AwareFrame.self, using: .propertyList) { TCP() }
        }
        .wifiAware { $0.performanceMode = .realtime }
    }

    /// Owns `connection` until it drops: registers it, reads frames, answers
    /// requests and wakes up waiting senders.
    private func use(_ connection: NetworkConnection<AwareWireProtocol>,
                     device: WAPairedDevice.ID?,
                     dialled: Bool) async {
        let id = LinkID()
        let link = Link(connection: connection, device: device, dialled: dialled)
        links[id] = link

        let reader = Task { [weak self] in
            do {
                while !Task.isCancelled {
                    let (frame, _) = try await connection.receive()
                    guard frame.wire.count <= WireFrame.maxFrameBytes,
                          let message = WireMessage.decode(frame.wire) else { continue }
                    if frame.isReply {
                        link.resolve(message.txID, with: message)
                    } else {
                        Task { [weak self] in await self?.answer(message, on: id, over: connection) }
                    }
                }
            } catch {
                Log.net.debug("Wi-Fi Aware link closed: \(String(describing: error), privacy: .public)")
            }
        }
        link.reader = reader
        onLinkOpened?(id)

        await reader.value
        if links[id] === link { links[id] = nil }
        link.failAll()
    }

    private func answer(_ message: WireMessage,
                        on id: LinkID,
                        over connection: NetworkConnection<AwareWireProtocol>) async {
        guard let reply = await onRequest?(message, id),
              let data = try? reply.encodedJSON() else { return }
        try? await connection.send(AwareFrame(isReply: true, wire: data))
    }

    /// Ends a link: its reader stops, `use` returns, and the connection is
    /// released (the new API closes a connection when nothing holds it).
    private func drop(_ id: LinkID) {
        guard let link = links.removeValue(forKey: id) else { return }
        close(link)
    }

    private func close(_ link: Link) {
        link.reader?.cancel()
        link.failAll()
    }
}

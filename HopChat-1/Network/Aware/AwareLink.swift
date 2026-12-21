import Foundation
import Network
import WiFiAware

/// What travels over the test link.
nonisolated struct AwarePing: Codable, Sendable {
    enum Kind: Codable, Sendable {
        case text          // a typed message; the other phone echoes it
        case textReply     // the echo, carrying back the sender's `sentAt`
        case blob          // a photo-sized block of bytes, for the speed test
        case blobReply     // "got all `size` bytes"
        case heartbeat     // every few seconds, so a dead link is noticed
    }

    let kind: Kind
    var text = ""
    let sentAt: Date
    var payload: Data? = nil
    var size = 0
}

/// Binary property lists over TCP: each `send` arrives as one whole
/// `AwarePing`, and `payload` stays raw bytes (JSON would make it base64).
@available(iOS 26, *)
typealias AwareProtocol = Coder<AwarePing, AwarePing, NetworkPropertyListCoder>

@available(iOS 26, *)
@MainActor @Observable
final class AwareLink {
    enum Status: Equatable {
        case idle, waiting, connected(String), reconnecting, failed(String)
    }

    var status: Status = .idle
    /// Read when Listen or Connect is tapped. Realtime wakes the radio more
    /// often: lower latency, more battery.
    var realtime = false
    private(set) var log: [String] = []

    private var connection: NetworkConnection<AwareProtocol>?
    private var job: Task<Void, Never>?
    private var reader: Task<Void, Error>?

    var isConnected: Bool {
        if case .connected = status { return true }
        return false
    }

    // MARK: - Roles

    /// Phone A: accept paired phones. When a link drops, keep listening, so
    /// the other phone can come straight back.
    func listen() {
        let datapath: WAPublisherListener.DatapathParameters = realtime ? .realtime : .defaults
        let parameters = makeParameters()
        start("Listening (\(modeName))") {
            let listener = try NetworkListener(
                for: .wifiAware(.connecting(to: .pocService, from: .allPairedDevices, datapath: datapath)),
                using: parameters
            )
            try await listener.run { connection in
                await self.talk(over: connection, to: "a paired phone")
                guard !Task.isCancelled else { return }   // Disconnect was tapped
                self.status = .waiting
                self.note("Waiting for the other phone to reconnect")
            }
        }
    }

    /// Phone B: find a listening paired phone and connect. When the link
    /// drops, look again and reconnect.
    func connect() {
        let parameters = makeParameters()
        start("Connecting (\(modeName))") {
            while !Task.isCancelled {
                let browser = NetworkBrowser(
                    for: .wifiAware(.connecting(to: .allPairedDevices, from: .pocService))
                )
                let endpoint = try await browser.run { found in
                    if let first = found.first { return .finish(first) }
                    return .continue
                }
                let connection = NetworkConnection(to: endpoint, using: parameters)
                await self.talk(over: connection, to: endpoint.device.name ?? "paired phone")
                guard !Task.isCancelled else { return }   // Disconnect was tapped
                self.status = .reconnecting
                self.note("Reconnecting…")
                try await Task.sleep(for: .seconds(1))
            }
        }
    }

    func stop() {
        job?.cancel()
        reader?.cancel()
        job = nil
        reader = nil
        connection = nil
        status = .idle
    }

    // MARK: - Sending

    func send(_ text: String) {
        guard !text.isEmpty else { return }
        transmit(AwarePing(kind: .text, text: text, sentAt: .now))
        note("→ \(text)")
    }

    /// Sends `megabytes` of bytes; the other phone answers once it has them
    /// all, and the time is logged as a transfer speed.
    func sendBlob(megabytes: Int) {
        let size = megabytes * 1_000_000
        transmit(AwarePing(kind: .blob, sentAt: .now, payload: Data(count: size), size: size))
        note("→ \(megabytes) MB block")
    }

    private func transmit(_ ping: AwarePing) {
        guard let connection else { return }
        Task {
            do {
                try await connection.send(ping)
            } catch {
                note("Send failed: \(error.localizedDescription)")
                dropped()
            }
        }
    }

    // MARK: - Private

    private var modeName: String { realtime ? "realtime" : "bulk" }

    private func makeParameters() -> NWParametersBuilder<AwareProtocol> {
        let mode: WAPerformanceMode = realtime ? .realtime : .bulk
        return NWParametersBuilder.parameters {
            AwareProtocol(AwarePing.self, using: .propertyList) { TCP() }
        }
        .wifiAware { $0.performanceMode = mode }
    }

    /// Runs `work` in the background, and turns an error into `.failed`.
    private func start(_ message: String, _ work: @escaping @MainActor () async throws -> Void) {
        stop()
        log = []
        status = .waiting
        note(message)
        job = Task {
            do { try await work() } catch is CancellationError {
            } catch {
                status = .failed(error.localizedDescription)
                note("Failed: \(error.localizedDescription)")
            }
        }
    }

    /// Uses `connection` until it drops: reads in a child task, and sends a
    /// heartbeat every 3 s so a dead link fails a send instead of looking
    /// connected forever.
    private func talk(over connection: NetworkConnection<AwareProtocol>, to name: String) async {
        self.connection = connection
        status = .connected(name)
        note("Connected to \(name)")

        let reader = Task { try await self.read(connection) }
        let heartbeat = Task {
            while !Task.isCancelled {
                try await Task.sleep(for: .seconds(3))
                self.transmit(AwarePing(kind: .heartbeat, sentAt: .now))
            }
        }
        self.reader = reader
        let result = await withTaskCancellationHandler {
            await reader.result
        } onCancel: {
            reader.cancel()
        }
        heartbeat.cancel()
        if self.connection === connection { self.connection = nil }
        if case .failure(let error) = result, !(error is CancellationError) {
            note("Link dropped: \(error.localizedDescription)")
        } else {
            note("Link dropped")
        }
    }

    private func read(_ connection: NetworkConnection<AwareProtocol>) async throws {
        while true {
            let (ping, _) = try await connection.receive()
            switch ping.kind {
            case .text:
                note("← \(ping.text)")
                try await connection.send(AwarePing(kind: .textReply, text: ping.text, sentAt: ping.sentAt))
            case .textReply:
                note("✓ \(ping.text) came back in \(Self.ms(since: ping.sentAt)) ms")
            case .blob:
                note("← \(ping.size / 1_000_000) MB block")
                try await connection.send(AwarePing(kind: .blobReply, sentAt: ping.sentAt, size: ping.payload?.count ?? 0))
            case .blobReply:
                let ms = Self.ms(since: ping.sentAt)
                let mbps = Double(ping.size) / 1_000_000 / (Double(max(ms, 1)) / 1000)
                note("✓ \(ping.size / 1_000_000) MB took \(ms) ms · \(String(format: "%.1f", mbps)) MB/s")
            case .heartbeat:
                break
            }
        }
    }

    /// A send failed: stop reading, so `talk` returns and the role reconnects.
    private func dropped() {
        reader?.cancel()
    }

    private func note(_ line: String) {
        log.append("\(Self.clock.string(from: .now))  \(line)")
    }

    private static func ms(since date: Date) -> Int {
        Int(Date.now.timeIntervalSince(date) * 1000)
    }

    private static let clock: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()
}

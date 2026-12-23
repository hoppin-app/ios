import AVFoundation
import Foundation
import Observation

@MainActor
protocol VoiceAudioPlayer: AnyObject {
    var isPlaying: Bool { get }
    var currentTime: TimeInterval { get set }
    func play() -> Bool
    func pause()
    func stop()
}

extension AVAudioPlayer: VoiceAudioPlayer {}

@MainActor
@Observable
final class VoicePlayback {
    struct MessageID: Hashable {
        let conversationID: String
        let messageID: String
    }

    static let shared = VoicePlayback()

    private(set) var currentID: MessageID?
    private(set) var isPlaying = false
    private(set) var elapsedSeconds = 0
    /// Changes many times a second while playing. Read it only in small
    /// views like PlaybackBars, so a whole bubble doesn't redraw each time.
    private(set) var currentTime: TimeInterval = 0

    @ObservationIgnored private var player: (any VoiceAudioPlayer)?
    @ObservationIgnored private var progressTask: Task<Void, Never>?
    @ObservationIgnored private let activateSession: () throws -> Void

    init(activateSession: @escaping () throws -> Void = {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback, mode: .spokenAudio)
        try session.setActive(true)
    }) {
        self.activateSession = activateSession
    }

    func toggle(id: MessageID, player newPlayer: any VoiceAudioPlayer) throws {
        if currentID == id && isPlaying {
            player?.pause()
            if let time = player?.currentTime, let elapsed = VoiceDuration.seconds(time) {
                elapsedSeconds = elapsed
                currentTime = time
            }
            isPlaying = false
            progressTask?.cancel()
            progressTask = nil
            return
        }

        if currentID != id {
            stop()
        }
        do {
            try activateSession()
            guard newPlayer.play() else { throw PlaybackError.couldNotPlay }
        } catch {
            stop()
            throw error
        }

        player = newPlayer
        currentID = id
        isPlaying = true
        progressTask?.cancel()
        progressTask = Task { [weak self] in
            while !Task.isCancelled && newPlayer.isPlaying {
                let time = newPlayer.currentTime
                self?.currentTime = time
                if let elapsed = VoiceDuration.seconds(time), elapsed != self?.elapsedSeconds {
                    self?.elapsedSeconds = elapsed
                }
                try? await Task.sleep(for: .milliseconds(100))
            }
            guard !Task.isCancelled else { return }
            self?.stop()
        }
    }

    func stop(ifCurrent id: MessageID) {
        guard currentID == id else { return }
        stop()
    }

    private func stop() {
        progressTask?.cancel()
        progressTask = nil
        player?.stop()
        player?.currentTime = 0
        player = nil
        currentID = nil
        isPlaying = false
        elapsedSeconds = 0
        currentTime = 0
    }

    enum PlaybackError: Error {
        case couldNotPlay
    }
}

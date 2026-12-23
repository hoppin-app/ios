import AVFoundation
import Combine
import Foundation
import os
import Observation

nonisolated enum VoiceDuration {
    static func seconds(_ duration: TimeInterval, roundUp: Bool = false) -> Int? {
        guard duration.isFinite, duration >= 0, duration < Double(Int.max / 2) else { return nil }
        return Int(roundUp ? duration.rounded(.up) : duration.rounded(.down))
    }

    static func format(_ seconds: Int) -> String {
        "\(seconds / 60):\(String(format: "%02d", seconds % 60))"
    }
}

@Observable final class VoiceLevels{
    var samples: [CGFloat] = []
}

@MainActor
final class VoiceRecorder: ObservableObject {
    static let maxDuration: TimeInterval = 60

    @Published private(set) var isRecording = false
    @Published private(set) var isRequestingPermission = false
    @Published private(set) var recording: Data?
    @Published private(set) var elapsedSeconds = 0
    @Published private(set) var recordedDurationSeconds: Int?
    @Published var error: String?
    let levels = VoiceLevels()

    private var recorder: AVAudioRecorder?
    private var fileURL: URL?
    private var limitTask: Task<Void, Never>?
    private var elapsedTask: Task<Void, Never>?
    private var generation = 0
    private var ownsAudioSession = false

    func start() async {
        guard !isRecording, !isRequestingPermission else { return }
        error = nil
        recording = nil
        elapsedSeconds = 0
        levels.samples = []
        recordedDurationSeconds = nil
        generation += 1
        let currentGeneration = generation
        isRequestingPermission = true
        let permitted = await AVAudioApplication.requestRecordPermission()
        guard currentGeneration == generation else { return }
        isRequestingPermission = false
        guard permitted else {
            error = String(localized: "Allow microphone access in Settings to record a voice message.")
            return
        }

        do {
            let url = ConversationStore.shared.directory
                .appendingPathComponent("recording-\(UUID().uuidString).m4a")
            fileURL = url
            try Data().write(to: url, options: StorageProtection.writingOptions)
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .default)
            try session.setActive(true)
            ownsAudioSession = true
            let settings: [String: Any] = [
                AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
                AVSampleRateKey: 24_000,
                AVNumberOfChannelsKey: 1,
                AVEncoderBitRateKey: 32_000
            ]
            let recorder = try AVAudioRecorder(url: url, settings: settings)
            recorder.isMeteringEnabled = true
            guard recorder.record(forDuration: Self.maxDuration) else {
                throw RecordingError.couldNotStart
            }
            self.recorder = recorder
            isRecording = true
            elapsedTask = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(80))
                    guard !Task.isCancelled, let self, self.isRecording else { return }
                    recorder.updateMeters()
                    let decibels = recorder.averagePower(forChannel: 0)
                    self.levels.samples.append(CGFloat(max(0, (decibels + 50) / 50)))
                    if recorder.isRecording,
                       let elapsed = VoiceDuration.seconds(recorder.currentTime),
                       elapsed != self.elapsedSeconds {
                        self.elapsedSeconds = min(elapsed, Int(Self.maxDuration))
                    }
                }
            }
            limitTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(Self.maxDuration))
                guard !Task.isCancelled else { return }
                self?.stop()
            }
        } catch {
            Log.ui.error("Could not start voice recording: \(String(describing: error), privacy: .public)")
            cleanup()
            self.error = String(localized: "Couldn't start recording.")
        }
    }

    func stop() {
        guard isRecording, let fileURL else { return }
        recorder?.stop()
        isRecording = false
        do {
            let data = try Data(contentsOf: fileURL)
            guard !data.isEmpty, data.count <= ChatPayload.maxAudioBytes else {
                throw RecordingError.invalidSize
            }
            let player = try AVAudioPlayer(data: data)
            guard let duration = VoiceDuration.seconds(player.duration, roundUp: true) else {
                throw RecordingError.invalidDuration
            }
            recordedDurationSeconds = duration
            recording = data
        } catch {
            Log.ui.error("Could not finish voice recording: \(String(describing: error), privacy: .public)")
            self.error = String(localized: "Couldn't prepare that voice message.")
        }
        
        cleanup()
    }

    func cancel() {
        generation += 1
        isRequestingPermission = false
        recorder?.stop()
        isRecording = false
        recording = nil
        elapsedSeconds = 0
        levels.samples = []
        recordedDurationSeconds = nil
        cleanup()
    }

    private func cleanup() {
        limitTask?.cancel()
        limitTask = nil
        elapsedTask?.cancel()
        elapsedTask = nil
        recorder = nil
        if let fileURL {
            do { try FileManager.default.removeItem(at: fileURL) }
            catch { Log.store.error("Could not remove recording: \(String(describing: error), privacy: .public)") }
        }
        fileURL = nil
        if ownsAudioSession {
            do { try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
            catch { Log.ui.error("Could not deactivate audio session: \(String(describing: error), privacy: .public)") }
            ownsAudioSession = false
        }
    }

    private enum RecordingError: Error {
        case couldNotStart, invalidSize, invalidDuration
    }
}

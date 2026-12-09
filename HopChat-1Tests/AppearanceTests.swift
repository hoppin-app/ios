//
//  AppearanceTests.swift
//  HopChat-1Tests
//
//  Bubble colours (what is stored, and text that stays readable on any of
//  them) and background drawings (kept as files, back in the order they were
//  made, gone with their files).
//

import Testing
import Foundation
import PencilKit
@testable import HopChat_1

@Suite("Voice message duration")
struct VoiceDurationTests {
    @Test("recording elapsed time and total duration display correctly")
    func formatting() throws {
        let elapsed = try #require(VoiceDuration.seconds(59.9))
        let total = try #require(VoiceDuration.seconds(59.9, roundUp: true))
        #expect(VoiceDuration.format(0) == "0:00")
        #expect(VoiceDuration.format(elapsed) == "0:59")
        #expect(VoiceDuration.format(total) == "1:00")
        #expect(VoiceDuration.format(try #require(VoiceDuration.seconds(0.1, roundUp: true))) == "0:01")
        #expect(VoiceDuration.format(61) == "1:01")
    }

    @MainActor
    private final class FakeVoicePlayer: VoiceAudioPlayer {
        var isPlaying = false
        var currentTime: TimeInterval = 0
        var canPlay = true
        var stopCount = 0

        func play() -> Bool {
            isPlaying = canPlay
            return canPlay
        }

        func pause() { isPlaying = false }
        func stop() {
            isPlaying = false
            stopCount += 1
        }
    }

    @MainActor
    @Suite("Voice message playback")
    struct VoicePlaybackTests {
        @Test("starting another message stops and resets the previous one")
        func onlyOneMessagePlays() throws {
            let playback = VoicePlayback(activateSession: {})
            let first = FakeVoicePlayer()
            let second = FakeVoicePlayer()
            let firstID = VoicePlayback.MessageID(conversationID: "one", messageID: "message")
            let secondID = VoicePlayback.MessageID(conversationID: "two", messageID: "message")

            try playback.toggle(id: firstID, player: first)
            first.currentTime = 3
            try playback.toggle(id: secondID, player: second)
            #expect(!first.isPlaying)
            #expect(first.currentTime == 0)
            #expect(first.stopCount == 1)
            #expect(second.isPlaying)
            #expect(playback.currentID == secondID)
            #expect(playback.isPlaying)
            playback.stop(ifCurrent: firstID)
            #expect(second.isPlaying)
            playback.stop(ifCurrent: secondID)
            #expect(!second.isPlaying)
            #expect(playback.currentID == nil)
        }

        @Test("pausing and resuming a message keeps its position")
        func pauseAndResume() throws {
            let playback = VoicePlayback(activateSession: {})
            let player = FakeVoicePlayer()
            let id = VoicePlayback.MessageID(conversationID: "one", messageID: "message")
            try playback.toggle(id: id, player: player)
            player.currentTime = 5.5
            try playback.toggle(id: id, player: player)
            #expect(!playback.isPlaying)
            #expect(playback.elapsedSeconds == 5)
            try playback.toggle(id: id, player: player)
            #expect(player.isPlaying)
            #expect(player.currentTime == 5.5)
            playback.stop(ifCurrent: id)
        }

        @Test("a failed new playback does not leave the previous message playing")
        func failedPlayback() throws {
            let playback = VoicePlayback(activateSession: {})
            let first = FakeVoicePlayer()
            let failing = FakeVoicePlayer()
            failing.canPlay = false
            let firstID = VoicePlayback.MessageID(conversationID: "one", messageID: "first")
            let failingID = VoicePlayback.MessageID(conversationID: "one", messageID: "second")
            try playback.toggle(id: firstID, player: first)
            #expect(throws: VoicePlayback.PlaybackError.self) {
                try playback.toggle(id: failingID, player: failing)
            }
            #expect(!first.isPlaying)
            #expect(playback.currentID == nil)
            #expect(!playback.isPlaying)
        }

        @Test("completion resets playback and an old progress task cannot stop the next message")
        func completionAndSwitch() async throws {
            let playback = VoicePlayback(activateSession: {})
            let first = FakeVoicePlayer()
            let second = FakeVoicePlayer()
            let firstID = VoicePlayback.MessageID(conversationID: "one", messageID: "first")
            let secondID = VoicePlayback.MessageID(conversationID: "one", messageID: "second")
            try playback.toggle(id: firstID, player: first)
            await Task.yield()
            try playback.toggle(id: secondID, player: second)
            try await Task.sleep(for: .milliseconds(650))
            #expect(playback.currentID == secondID)
            #expect(second.isPlaying)
            second.currentTime = 8
            second.isPlaying = false
            try await Task.sleep(for: .milliseconds(650))
            #expect(playback.currentID == nil)
            #expect(second.currentTime == 0)
        }
    }

    @Test("invalid durations cannot reach the formatter")
    func invalidDurations() {
        #expect(VoiceDuration.seconds(-1) == nil)
        #expect(VoiceDuration.seconds(.infinity) == nil)
        #expect(VoiceDuration.seconds(.nan) == nil)
        #expect(VoiceDuration.seconds(Double.greatestFiniteMagnitude) == nil)
    }
}

@Suite("BubbleColor")
struct BubbleColorTests {

    @Test("empty or unreadable falls back to the violet")
    func fallback() {
        #expect(BubbleColor.hex(from: "") == BubbleColor.defaultHex)
        #expect(BubbleColor.hex(from: "not a colour") == BubbleColor.defaultHex)
        #expect(BubbleColor.hex(from: "1f6feb") == "#1F6FEB")
    }

    @Test("text is white on dark colours and ink on light ones")
    func legibleText() {
        #expect(!BubbleColor.prefersDarkText(BubbleColor.defaultHex))
        #expect(!BubbleColor.prefersDarkText("#3A3A45"))
        #expect(BubbleColor.prefersDarkText("#AB9CFF"))
        #expect(BubbleColor.prefersDarkText("#FFD43B"))
    }

    @Test("every preset reads back as itself")
    func presets() {
        for preset in BubbleColor.presets {
            #expect(BubbleColor.hex(from: preset.hex) == preset.hex)
        }
    }
}

@MainActor
@Suite("BackgroundDrawings")
struct BackgroundDrawingsTests {

    @Test("drawings are kept as files and come back in the order they were made")
    func persistence() {
        let temp = TempDirectory()
        let directory = temp.url.appendingPathComponent("drawings", isDirectory: true)
        let drawings = BackgroundDrawings(directory: directory)
        #expect(drawings.add(PKDrawing()))
        #expect(drawings.add(PKDrawing()))
        #expect(drawings.add(PKDrawing()))
        let ids = drawings.items.map(\.id)

        #expect(BackgroundDrawings(directory: directory).items.map(\.id) == ids)

        drawings.remove(id: ids[1])
        #expect(BackgroundDrawings(directory: directory).items.map(\.id) == [ids[0], ids[2]])
    }

    @Test("no more than the limit")
    func limit() {
        let temp = TempDirectory()
        let drawings = BackgroundDrawings(directory: temp.url.appendingPathComponent("drawings", isDirectory: true))
        for _ in 0..<BackgroundDrawings.limit {
            drawings.add(PKDrawing())
        }
        #expect(!drawings.canAdd)
        #expect(!drawings.add(PKDrawing()))
        #expect(drawings.items.count == BackgroundDrawings.limit)
    }

    @Test("removeAll leaves nothing to load")
    func removeAll() {
        let temp = TempDirectory()
        let directory = temp.url.appendingPathComponent("drawings", isDirectory: true)
        let drawings = BackgroundDrawings(directory: directory)
        drawings.add(PKDrawing())
        drawings.removeAll()
        #expect(drawings.items.isEmpty)
        #expect(BackgroundDrawings(directory: directory).items.isEmpty)
    }
}

//
//  VoiceShape.swift
//  HopChat-1
//
//  Created by Rodrigo Loução on 23/12/2026.
//


import AVFoundation

/// How loud a voice message is from start to end, for its bars.
nonisolated enum VoiceShape {
    static let barCount = 30

    /// 0 for silence (-50 dB or quieter), 1 for the loudest.
    static func level(decibels: Float) -> CGFloat {
        CGFloat(max(0, (decibels + 50) / 50))
    }

    static func read(from url: URL, bars: Int = barCount) throws -> [CGFloat] {
        let file = try AVAudioFile(forReading: url)
        guard file.length > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat,
                                            frameCapacity: AVAudioFrameCount(file.length)) else { return [] }
        try file.read(into: buffer)
        guard let samples = buffer.floatChannelData?[0] else { return [] }

        let perBar = Int(buffer.frameLength) / bars
        guard perBar > 0 else { return [] }
        return (0..<bars).map { bar in
            let piece = UnsafeBufferPointer(start: samples + bar * perBar, count: perBar)
            let average = piece.reduce(0) { $0 + $1 * $1 } / Float(perBar)
            return level(decibels: 10 * log10(average))
        }
    }
}
//
//  SoundBars.swift
//  HopChat-1
//
//  Created by Rodrigo Loução on 23/12/2026.
//

import SwiftUI

struct SoundBars: View {
    
    let levels: VoiceLevels
    let isRecording: Bool
    let color: Color
    
    var body: some View {
        GeometryReader { geo in
            let bars = visibleBars(count: Int(geo.size.width / 5 ))
            
            HStack(spacing: 2) {
                ForEach(bars.indices, id:\.self){ index in
                    Capsule()
                        .fill(color)
                        .frame(width: 3, height: 4 + bars[index] * 22)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
        }.frame(height: 28)
    }
    
    private func visibleBars(count: Int) -> [CGFloat] {
        let all = levels.samples
        if isRecording || all.count <= count { return Array(all.suffix(count))}
        return (0..<count).map { all[$0 * all.count / count ]}
    }
}

/// The bars of a voice message in the chat. They fill in while it plays.
struct PlaybackBars: View {
    let levels: [CGFloat]
    let id: VoicePlayback.MessageID
    let duration: TimeInterval
    let color: Color

    private let playback = VoicePlayback.shared

    /// How much has played, from 0 to 1. All of it when it isn't playing or
    /// paused, so the bars are solid.
    private var progress: Double {
        guard playback.currentID == id, duration > 0 else { return 1 }
        return playback.currentTime / duration
    }

    var body: some View {
        let played = progress * Double(levels.count)
        HStack(spacing: 2) {
            ForEach(levels.indices, id: \.self) { index in
                Capsule()
                    .fill(color.opacity(Double(index) < played ? 1 : 0.4))
                    .frame(width: 3, height: 4 + levels[index] * 20)
            }
        }
        .frame(height: 24)
    }
}

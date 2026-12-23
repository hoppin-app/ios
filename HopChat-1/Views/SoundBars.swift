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

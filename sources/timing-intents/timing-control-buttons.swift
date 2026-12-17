#if !ZERO_TAP_APP
import Foundation
import SwiftUI

struct TimingControlButtons: View {
    let timerID: UUID?
    let isPaused: Bool
    var canToggle = true

    #if os(watchOS)
    private let size: CGFloat = 32
    private let spacing: CGFloat = 4
    #else
    private let size: CGFloat = 44
    private let spacing: CGFloat = 8
    #endif

    private let accent = Color(red: 200.0 / 255, green: 250.0 / 255, blue: 69.0 / 255)

    var body: some View {
        HStack(spacing: spacing) {
            if canToggle {
                button(isPaused ? .resume : .pause, symbol: isPaused ? "play.fill" : "pause.fill",
                       label: isPaused ? "phone.resume" : "phone.pause")
            }
            button(.reset, symbol: "arrow.counterclockwise", label: "timing.control.reset")
        }
    }

    private func button(_ action: TimingControl, symbol: String, label: LocalizedStringKey) -> some View {
        Button(intent: TimingControlIntent(action, timerID: timerID)) {
            Image(systemName: symbol)
                .font(.subheadline.weight(.semibold))
                .frame(width: size, height: size)
                .foregroundStyle(action == .reset ? Color.black : Color.white)
                .background(action == .reset ? accent : Color.white.opacity(0.16), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(label))
    }
}
#endif

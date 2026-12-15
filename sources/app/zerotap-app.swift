import SwiftUI

@main
struct ZeroTapApp: App {
    #if os(watchOS)
    @State private var timerStore = TimerStore.live()
    #endif

    var body: some Scene {
        WindowGroup {
            #if os(watchOS)
            WatchHomeView(store: timerStore)
                .preferredColorScheme(.dark)
            #else
            StopwatchView()
                .preferredColorScheme(.dark)
            #endif
        }
    }
}

struct StopwatchView: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.isLuminanceReduced) private var isLuminanceReduced
    @State private var stopwatch = Stopwatch()

    #if os(watchOS)
    private let digitSize: CGFloat = 44
    private let buttonSize: CGFloat = 64
    private let padding: CGFloat = 8
    #else
    private let digitSize: CGFloat = 88
    private let buttonSize: CGFloat = 88
    private let padding: CGFloat = 24
    #endif

    var body: some View {
        GeometryReader { geometry in
            VStack(spacing: 24) {
                Spacer(minLength: 0)
                TimelineView(.animation(
                    minimumInterval: isLuminanceReduced ? 1 : 1 / 60,
                    paused: !stopwatch.isRunning || scenePhase != .active
                )) { _ in
                    Text(Stopwatch.display(stopwatch.elapsed()))
                        .font(.system(size: digitSize, weight: .thin))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.4)
                        .accessibilityLabel("Elapsed time")
                        .accessibilityIdentifier("elapsed-time")
                }
                Spacer(minLength: 0)
                HStack {
                    control(
                        stopwatch.isRunning ? "Stop" : "Start",
                        symbol: stopwatch.isRunning ? "stop.fill" : "play.fill",
                        identifier: "start-stop"
                    ) { stopwatch.toggle() }
                    Spacer(minLength: 8)
                    control("Reset", symbol: "arrow.counterclockwise", identifier: "reset") {
                        stopwatch.reset()
                    }
                    .accessibilityHint("Immediately resets to zero, preserving the running state")
                }
                #if os(iOS)
                Spacer(minLength: 0)
                #endif
            }
            .padding(padding)
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .background(.black)
    }

    private func control(
        _ title: String, symbol: String, identifier: String, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: symbol)
                Text(title).font(.caption)
            }
            .foregroundStyle(.white)
            .frame(width: buttonSize, height: buttonSize)
            .background(Color(white: 0.14), in: Circle())
            .overlay(Circle().strokeBorder(Color(white: 0.3), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityIdentifier(identifier)
    }
}

#Preview { StopwatchView().preferredColorScheme(.dark) }

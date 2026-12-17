import SwiftUI

enum PhoneTheme {
    static let accent = Color(red: 200.0 / 255, green: 250.0 / 255, blue: 69.0 / 255)
    static let card = Color(uiColor: .secondarySystemGroupedBackground)
    static let control = Color(uiColor: .tertiarySystemGroupedBackground)
    static let supportingText = Color(red: 161.0 / 255, green: 161.0 / 255, blue: 166.0 / 255)
    static let secondaryDigits = Color(red: 209.0 / 255, green: 209.0 / 255, blue: 214.0 / 255)
    static let progressTrack = Color(uiColor: .systemGray3)
    static let margin: CGFloat = 16
}

struct PhoneHomeView: View {
    private enum ScrollSpace {
        static let name = "phone-home"
        static let top = "phone-top"
    }

    let store: TimerStore

    @Environment(\.scenePhase) private var scenePhase
    @State private var chronoIsAboveViewport = false
    @State private var editor: PhoneTimerEditorTarget?

    private var liveTiming: PhoneLiveTiming {
        PhoneLiveTiming(board: store.board, stopwatch: store.stopwatch, isForeground: scenePhase == .active)
    }

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView {
                VStack(alignment: .leading, spacing: 32) {
                    VStack(alignment: .leading, spacing: 24) {
                        Text("ZeroTap")
                            .font(.largeTitle.bold())
                            .accessibilityAddTraits(.isHeader)
                            .id(ScrollSpace.top)
                        stopwatchSection
                    }
                    timerSection
                }
                .padding(.horizontal, PhoneTheme.margin)
                .padding(.vertical, 16)
                .frame(maxWidth: 520)
                .frame(maxWidth: .infinity)
            }
            .coordinateSpace(name: ScrollSpace.name)
            .onPreferenceChange(ChronoOffscreenKey.self) { chronoIsAboveViewport = $0 }
            .overlay(alignment: .top) {
                if chronoIsAboveViewport && store.stopwatch.isRunning {
                    Button {
                        withAnimation { scroll.scrollTo(ScrollSpace.top, anchor: .top) }
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "stopwatch")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(PhoneTheme.accent)
                            stopwatchReadout(compact: true)
                        }
                        .padding(.horizontal, 12)
                        .frame(minHeight: 44)
                        .background(PhoneTheme.card, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("phone.chrono.scroll_to_top")
                    .accessibilityIdentifier("chrono-pinned-btn")
                    .padding(.horizontal, PhoneTheme.margin)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .background(.black.opacity(0.94))
                }
            }
        }
        .background { Color.black.ignoresSafeArea() }
        .tint(PhoneTheme.accent)
        .onChange(of: scenePhase, initial: true) { _, phase in
            store.setForeground(phase == .active)
        }
        .onChange(of: liveTiming, initial: true) { _, timing in
            PhoneLiveActivity.shared.update(timing)
        }
        .sheet(item: $editor) { target in
            PhoneTimerEditor(store: store, target: target)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(24)
        }
    }

    private var stopwatchSection: some View {
        VStack(spacing: 24) {
            VStack(spacing: 8) {
                Text("phone.chrono")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(PhoneTheme.supportingText)
                stopwatchReadout(compact: false)
                    .background {
                        GeometryReader { proxy in
                            Color.clear.preference(
                                key: ChronoOffscreenKey.self,
                                value: proxy.frame(in: .named(ScrollSpace.name)).maxY <= 0
                            )
                        }
                    }
                    .accessibilityIdentifier("chrono-elapsed")
            }
            HStack(spacing: 8) {
                Button(action: store.toggleStopwatch) {
                    Image(systemName: store.stopwatch.isRunning ? "pause.fill" : "play.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .frame(width: 36, height: 36)
                        .background(PhoneTheme.control, in: Circle())
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(stopwatchAction)
                .accessibilityIdentifier("chrono-toggle-btn")

                Button(action: store.resetStopwatch) {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(store.stopwatch.isRunning ? .black : PhoneTheme.accent)
                        .frame(width: 52, height: 52)
                        .background(PhoneTheme.accent.opacity(store.stopwatch.isRunning ? 1 : 0.18), in: Circle())
                }
                .accessibilityLabel("phone.chrono.reset")
                .accessibilityIdentifier("chrono-reset-btn")
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity)
    }

    private var stopwatchAction: LocalizedStringKey {
        if store.stopwatch.isRunning { return "phone.pause" }
        return store.stopwatch.elapsed() == .zero ? "phone.start" : "phone.resume"
    }

    private func stopwatchReadout(compact: Bool) -> some View {
        TimelineView(.animation(
            minimumInterval: 1 / 30,
            paused: !store.stopwatch.isRunning || scenePhase != .active
        )) { _ in
            let parts = Stopwatch.displayParts(store.stopwatch.elapsed())
            let separator = Locale.current.decimalSeparator ?? "."
            let main = Text(parts.main).font(.system(size: compact ? 20 : 96, weight: .semibold))
            let fraction = Text("\(separator)\(parts.fraction)")
                .font(.system(size: compact ? 15 : 40, weight: .semibold))
                .foregroundColor(PhoneTheme.secondaryDigits)
            Text("\(main)\(fraction)")
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.45)
                .accessibilityLabel("phone.chrono")
                .accessibilityValue("\(parts.main)\(separator)\(parts.fraction)")
        }
    }

    private var timerSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("phone.timers")
                .font(.title2.bold())
                .accessibilityAddTraits(.isHeader)

            LazyVStack(spacing: 12) {
                ForEach(store.presets) { preset in
                    PhoneTimerCard(preset: preset, store: store) {
                        editor = .edit(preset)
                    }
                }
            }

            Button {
                editor = .new
            } label: {
                Image(systemName: "plus")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(PhoneTheme.accent)
                    .frame(width: 56, height: 56)
                    .background(PhoneTheme.card, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("timer.add")
            .accessibilityIdentifier("timer-add-btn")
            .padding(.top, 4)
            .frame(maxWidth: .infinity)
        }
    }
}

private struct ChronoOffscreenKey: PreferenceKey {
    static let defaultValue = false

    static func reduce(value: inout Bool, nextValue: () -> Bool) {
        value = value || nextValue()
    }
}

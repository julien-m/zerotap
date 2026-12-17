import SwiftUI

/// Where the timer editor opens: a new timer or an existing one.
enum TimerEditorTarget: Hashable, Identifiable {
    case new
    case existing(UUID)

    var id: Self { self }
}

/// Single scrolling watch screen: the stopwatch on top, reusable timers below.
///
/// While the stopwatch runs and its large digits have scrolled out of view, a compact
/// readout sits in the native top bar; tapping it scrolls back up.
struct WatchHomeView: View {
    private static let chronoAnchor = "chrono"
    private static let timersAnchor = "timers"

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.isLuminanceReduced) private var isLuminanceReduced
    @State private var isChronoScrolledAway = false
    @State private var editorTarget: TimerEditorTarget?
    @State private var widgetRequest: UUID?
    let store: TimerStore

    private var allowsInAppFeedback: Bool {
        // The Always On scene can still deliver haptics while ZeroTap is visible with the wrist down.
        scenePhase == .active || (scenePhase == .inactive && isLuminanceReduced)
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: Spacing.base) {
                        ChronoSection(
                            stopwatch: store.stopwatch,
                            isLive: scenePhase == .active,
                            isLuminanceReduced: isLuminanceReduced,
                            onReset: store.resetStopwatch,
                            onToggle: store.toggleStopwatch
                        )
                        .id(Self.chronoAnchor)
                        .onGeometryChange(for: CGFloat.self) { geometry in
                            geometry.frame(in: .scrollView).maxY
                        } action: { maxY in
                            if isChronoScrolledAway {
                                if maxY > Spacing.base + Spacing.xsmall { isChronoScrolledAway = false }
                            } else if maxY < Spacing.base {
                                isChronoScrolledAway = true
                            }
                        }
                        TimersSection(
                            store: store,
                            isLuminanceReduced: isLuminanceReduced,
                            onEdit: { editorTarget = .existing($0) },
                            onAdd: { editorTarget = .new }
                        )
                        .id(Self.timersAnchor)
                    }
                    .padding(.horizontal, Spacing.xsmall)
                    .padding(.bottom, Spacing.small)
                }
                .accessibilityIdentifier("home-scroll")
                .onChange(of: widgetRequest) { _, _ in
                    if let id = store.board.activePresetID {
                        proxy.scrollTo(id, anchor: .top)
                    } else {
                        proxy.scrollTo(Self.timersAnchor, anchor: .top)
                    }
                }
                .toolbar {
                    if store.stopwatch.isRunning && isChronoScrolledAway {
                        ToolbarItem(placement: .topBarLeading) {
                            CompactChronoButton(stopwatch: store.stopwatch, isLive: scenePhase == .active) {
                                withAnimation { proxy.scrollTo(Self.chronoAnchor, anchor: .top) }
                            }
                            .tint(WatchTheme.surface)
                        }
                    }
                }
            }
            .navigationDestination(item: $editorTarget) { target in
                TimerEditorView(store: store, target: target)
            }
        }
        .tint(WatchTheme.accent)
        .overlay {
            if case .advance? = store.visibleAlert?.kind {
                RoundedRectangle(cornerRadius: WatchTheme.screenCornerRadius)
                    .strokeBorder(WatchTheme.accent, lineWidth: 1.5)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .onOpenURL { url in
            guard url == CountdownWidgetState.url else { return }
            editorTarget = nil
            widgetRequest = UUID()
        }
        .onChange(of: allowsInAppFeedback, initial: true) { _, allowsFeedback in
            store.setForeground(allowsFeedback)
        }
    }
}

/// Large stopwatch with stable digits, a secondary fraction and compact actions.
private struct ChronoSection: View {
    let stopwatch: Stopwatch
    let isLive: Bool
    let isLuminanceReduced: Bool
    let onReset: () -> Void
    let onToggle: () -> Void

    var body: some View {
        VStack(spacing: Spacing.xsmall) {
            Text("Chrono")
                .font(.footnote)
                .foregroundStyle(WatchTheme.secondaryText)
            TimelineView(.animation(
                minimumInterval: isLuminanceReduced ? 1 : 1 / 30,
                paused: !stopwatch.isRunning || (!isLive && !isLuminanceReduced)
            )) { _ in
                let parts = Stopwatch.displayParts(stopwatch.elapsed())
                HStack(alignment: .firstTextBaseline, spacing: Spacing.xxs) {
                    Text(parts.main)
                        .font(.system(size: 46, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)
                    if !isLuminanceReduced {
                        Text(",\(parts.fraction)")
                            .font(.system(size: 22, weight: .medium, design: .rounded))
                            .foregroundStyle(WatchTheme.secondaryText)
                    }
                }
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Chrono")
                .accessibilityValue(isLuminanceReduced ? parts.main : "\(parts.main),\(parts.fraction)")
                .accessibilityIdentifier("chrono-elapsed")
            }
            HStack(spacing: Spacing.small) {
                Button {
                    onToggle()
                } label: {
                    Image(systemName: stopwatch.isRunning ? "pause.fill" : "play.fill")
                        .font(.footnote.weight(.semibold))
                        .frame(width: WatchTheme.compactControl, height: WatchTheme.compactControl)
                        .background(WatchTheme.control, in: Circle())
                        .frame(width: WatchTheme.minimumTarget, height: WatchTheme.minimumTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(primaryTitle + " le chrono")
                .accessibilityIdentifier("chrono-toggle-btn")

                Button {
                    onReset()
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(stopwatch.isRunning ? .black : WatchTheme.accent)
                        .frame(width: WatchTheme.minimumTarget, height: WatchTheme.minimumTarget)
                        .background(stopwatch.isRunning ? WatchTheme.accent : WatchTheme.accentFill, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Réinitialiser le chrono")
                .accessibilityHint("Revient à zéro en gardant l’état lancé ou arrêté")
                .accessibilityIdentifier("chrono-reset-btn")
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var primaryTitle: String {
        if stopwatch.isRunning { return "Pause" }
        return stopwatch.elapsed() == .zero ? "Démarrer" : "Reprendre"
    }
}

/// Compact running stopwatch for the top bar; returns to the large display when tapped.
private struct CompactChronoButton: View {
    let stopwatch: Stopwatch
    let isLive: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            TimelineView(.animation(minimumInterval: 1, paused: !isLive)) { _ in
                let parts = Stopwatch.displayParts(stopwatch.elapsed())
                HStack(alignment: .firstTextBaseline, spacing: Spacing.xxs) {
                    Image(systemName: "stopwatch")
                        .foregroundStyle(WatchTheme.accent)
                    Text(parts.main).foregroundStyle(.white)
                }
                .font(.footnote.weight(.semibold))
                .monospacedDigit()
                .lineLimit(1)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Chrono en cours")
                .accessibilityValue(parts.main)
            }
        }
        .accessibilityHint("Remonte au grand chrono")
        .accessibilityIdentifier("chrono-compact-btn")
    }
}

/// Reusable timers list with its header, empty state and add action.
private struct TimersSection: View {
    let store: TimerStore
    let isLuminanceReduced: Bool
    let onEdit: (UUID) -> Void
    let onAdd: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.small) {
            HStack(spacing: Spacing.small) {
                Text("Minuteurs").font(.headline)
                Text("\(store.presets.count)")
                    .font(.caption2.weight(.semibold))
                    .monospacedDigit()
                    .padding(.horizontal, Spacing.small)
                    .padding(.vertical, Spacing.xxs)
                    .background(WatchTheme.control, in: Capsule())
                    .accessibilityLabel("\(store.presets.count) minuteurs")
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("timers-header")

            if store.presets.isEmpty {
                Text("Ajoutez une durée réutilisable, par exemple pour un exercice ou une récupération.")
                    .font(.footnote)
                    .foregroundStyle(WatchTheme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("timers-empty-label")
            }

            ForEach(store.presets) { preset in
                TimerCard(
                    preset: preset,
                    store: store,
                    isLuminanceReduced: isLuminanceReduced,
                    onEdit: { onEdit(preset.id) }
                )
                .id(preset.id)
            }

            Button(action: onAdd) {
                Image(systemName: "plus")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(WatchTheme.accent)
                    .frame(width: WatchTheme.minimumTarget, height: WatchTheme.minimumTarget)
                    .background(WatchTheme.surface, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("timer.add"))
            .accessibilityIdentifier("timers-add-btn")
            .frame(maxWidth: .infinity)
        }
    }
}

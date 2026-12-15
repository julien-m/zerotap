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
/// readout sits in the top bar under the system time; tapping it scrolls back up.
struct WatchHomeView: View {
    private static let chronoAnchor = "chrono"

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.isLuminanceReduced) private var isLuminanceReduced
    @State private var isChronoScrolledAway = false
    /// Height reserved by the compact header; also the hysteresis band that prevents
    /// the header from flickering when its own inset shifts the measured chrono frame.
    private static let compactHeaderHeight: CGFloat = WatchTheme.minimumTarget
    @State private var editorTarget: TimerEditorTarget?
    let store: TimerStore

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
                                if maxY > Spacing.base + Self.compactHeaderHeight { isChronoScrolledAway = false }
                            } else if maxY < Spacing.base {
                                isChronoScrolledAway = true
                            }
                        }
                        TimersSection(
                            store: store,
                            isLive: scenePhase == .active,
                            isLuminanceReduced: isLuminanceReduced,
                            onEdit: { editorTarget = .existing($0) },
                            onAdd: { editorTarget = .new }
                        )
                    }
                    .padding(.horizontal, Spacing.xs)
                    .padding(.bottom, Spacing.sm)
                }
                .accessibilityIdentifier("home-scroll")
                // Below the native top bar and system time, never beside them.
                .safeAreaInset(edge: .top, spacing: 0) {
                    if store.stopwatch.isRunning && isChronoScrolledAway {
                        HStack(spacing: 0) {
                            Spacer(minLength: 0)
                            CompactChronoButton(stopwatch: store.stopwatch, isLive: scenePhase == .active) {
                                withAnimation { proxy.scrollTo(Self.chronoAnchor, anchor: .top) }
                            }
                        }
                        .padding(.horizontal, Spacing.xs)
                        .frame(height: Self.compactHeaderHeight)
                        .background(.black)
                    }
                }
            }
            .navigationDestination(item: $editorTarget) { target in
                TimerEditorView(store: store, target: target)
            }
        }
        .tint(WatchTheme.accent)
        .onChange(of: scenePhase, initial: true) { _, phase in
            store.setForeground(phase == .active)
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
        VStack(spacing: Spacing.xs) {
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
            HStack(spacing: Spacing.sm) {
                Button {
                    onReset()
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.footnote.weight(.semibold))
                        .frame(width: WatchTheme.compactControl, height: WatchTheme.compactControl)
                        .background(WatchTheme.control, in: Circle())
                        .frame(width: WatchTheme.minimumTarget, height: WatchTheme.minimumTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Réinitialiser le chrono")
                .accessibilityHint("Revient à zéro en gardant l’état lancé ou arrêté")
                .accessibilityIdentifier("chrono-reset-btn")

                Button {
                    onToggle()
                } label: {
                    Label(primaryTitle, systemImage: stopwatch.isRunning ? "pause.fill" : "play.fill")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, Spacing.base)
                        .frame(minWidth: 88, minHeight: WatchTheme.compactControl)
                        .background(WatchTheme.accent, in: Capsule())
                        .frame(minHeight: WatchTheme.minimumTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(primaryTitle + " le chrono")
                .accessibilityIdentifier("chrono-toggle-btn")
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
            TimelineView(.animation(minimumInterval: 1 / 10, paused: !isLive)) { _ in
                let parts = Stopwatch.displayParts(stopwatch.elapsed())
                HStack(alignment: .firstTextBaseline, spacing: Spacing.xxs) {
                    Image(systemName: "stopwatch")
                        .foregroundStyle(WatchTheme.accent)
                    Text(parts.main).foregroundStyle(.white)
                    Text(",\(parts.fraction)")
                        .font(.caption2)
                        .foregroundStyle(WatchTheme.secondaryText)
                }
                .font(.footnote.weight(.semibold))
                .monospacedDigit()
                .lineLimit(1)
                .padding(.horizontal, Spacing.sm)
                .padding(.vertical, Spacing.xs)
                .background(WatchTheme.surface, in: Capsule())
                .frame(minHeight: WatchTheme.minimumTarget)
                .contentShape(Rectangle())
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Chrono en cours")
                .accessibilityValue(parts.main)
            }
        }
        .buttonStyle(.plain)
        .accessibilityHint("Remonte au grand chrono")
        .accessibilityIdentifier("chrono-compact-btn")
    }
}

/// Reusable timers list with its header, empty state and add action.
private struct TimersSection: View {
    let store: TimerStore
    let isLive: Bool
    let isLuminanceReduced: Bool
    let onEdit: (UUID) -> Void
    let onAdd: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            HStack(spacing: Spacing.sm) {
                Text("Minuteurs").font(.headline)
                Text("\(store.presets.count)")
                    .font(.caption2.weight(.semibold))
                    .monospacedDigit()
                    .padding(.horizontal, Spacing.sm)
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
                    isLive: isLive,
                    isLuminanceReduced: isLuminanceReduced,
                    onEdit: { onEdit(preset.id) }
                )
            }

            Button(action: onAdd) {
                Label("Ajouter un minuteur", systemImage: "plus")
                    .font(.body.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: WatchTheme.minimumTarget)
                    .background(WatchTheme.surface, in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("timers-add-btn")
        }
    }
}

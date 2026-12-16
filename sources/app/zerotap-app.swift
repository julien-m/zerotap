import SwiftUI

@main
struct ZeroTapApp: App {
    @State private var timerStore = TimerStore.live

    var body: some Scene {
        WindowGroup {
            #if os(watchOS)
            WatchHomeView(store: timerStore)
                .preferredColorScheme(.dark)
            #elseif os(iOS)
            PhoneHomeView(store: timerStore)
                .preferredColorScheme(.dark)
            #endif
        }
    }
}

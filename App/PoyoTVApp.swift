import AVFoundation
import SwiftUI

@main
struct PoyoTVApp: App {
    init() {
        // Sound plays with the iPad on silent, and goes on in picture in picture.
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        // Room for the covers, so that they are there at once the next time.
        URLCache.shared = URLCache(memoryCapacity: 60_000_000, diskCapacity: 400_000_000)
    }

    var body: some Scene {
        WindowGroup {
            // The tests make their own screens and shouldn't have the real ones beside them.
            if !ProcessInfo.processInfo.environment.keys.contains(where: { $0.hasPrefix("XCTest") }) { MainScreen() }
        }
    }
}

private struct MainScreen: View {
    @StateObject private var library: Library
    @StateObject private var player: Player

    init() {
        let library = Library()
        _library = StateObject(wrappedValue: library)
        _player = StateObject(wrappedValue: Player(controller: WebViewController(), library: library))
    }

    var body: some View { RootView().environmentObject(library).environmentObject(player) }
}

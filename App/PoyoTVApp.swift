import AVFoundation
import SwiftUI

@main
struct PoyoTVApp: App {
    init() {
        // Sound plays with the iPad on silent, and goes on in picture in picture.
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
    }

    var body: some Scene {
        WindowGroup {
            // The tests make a web view of their own and shouldn't load the real site beside it.
            if !ProcessInfo.processInfo.environment.keys.contains(where: { $0.hasPrefix("XCTest") }) {
                WebScreen()
                    .ignoresSafeArea()
                    .background(Color.black)
            }
        }
    }
}

private struct WebScreen: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> WebViewController { WebViewController() }
    func updateUIViewController(_ controller: WebViewController, context: Context) {}
}

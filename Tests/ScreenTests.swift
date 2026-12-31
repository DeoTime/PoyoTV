import SwiftUI
import XCTest
@testable import PoyoTV

/// Draws every screen with the samples and leaves the pictures in /tmp/poyotv-screens. Only the covers come from the internet.
@MainActor
final class ScreenTests: XCTestCase {
    func testEveryScreenDraws() async throws {
        executionTimeAllowance = 240
        try Samples.answer()
        UserDefaults.standard.set("someone", forKey: "anilist_user")
        defer { UserDefaults.standard.removeObject(forKey: "anilist_user") }
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let show = try Samples.show()
        let library = Samples.library()
        library.toggleSaved(show)
        library.note(show, episode: 3)

        for (name, section, path, asks) in [
            ("home", .home, [], "home"), ("schedule", .schedule, [], "schedule"), ("list", .list, [], "lists"),
            ("search", .search, [], nil), ("streams", .streams, [], nil), ("show", .home, [show], "show"), ("finding", .home, [], nil), ("portrait", .home, [], nil)
        ] as [(String, RootView.Section, [Show], String?)] {
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: name == "portrait" ? .portrait : .landscapeRight))
            let player = Player(controller: WebViewController(opensAtLaunch: false), library: library)
            player.openPage = { _ in }
            let window = UIWindow(windowScene: scene)
            window.rootViewController = UIHostingController(
                rootView: RootView(section: section, path: path).environmentObject(library).environmentObject(player))
            window.isHidden = false
            if name == "finding" { player.watch(show, episode: 1) }
            try await Task.sleep(nanoseconds: 6_000_000_000)
            if let asks { XCTAssertTrue(Samples.asked.contains(asks), "\(name) asked for \(Samples.asked)") }
            let picture = UIGraphicsImageRenderer(bounds: window.bounds, format: .init(for: .init(displayScale: 1))).image { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            let folder = URL(filePath: "/tmp/poyotv-screens")
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? picture.jpegData(compressionQuality: 0.8)?.write(to: folder.appending(path: "\(name).jpg"))
            player.close()
            window.isHidden = true
        }
    }
}

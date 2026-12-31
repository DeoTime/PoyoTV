import SwiftUI
import XCTest
@testable import PoyoTV

@MainActor
final class PlayerLayoutTests: XCTestCase {
    private func fixture(_ title: String = "Silver Lake · Episode 4") throws -> StreamControls.Model {
        let data = Data(#"{"id":"sample","status":"ready","message":"Ready","audio":[{"id":1,"label":"Japanese"}],"subtitles":[{"id":2,"label":"English · ASS"}],"audioID":1,"subtitleID":2,"start":600,"duration":1440}"#.utf8)
        let stream = try JSONDecoder().decode(StreamAPI.Playback.self, from: data)
        return StreamControls.Model(title: title, stream: stream, time: 754, length: 1440, buffered: 723...863,
                                    ready: true, waiting: false, playing: true, filling: false, floating: false,
                                    canFloat: true, speed: 1)
    }

    func testTitleAndEpisodeHaveTheirOwnLines() throws {
        let episode = try fixture()
        XCTAssertEqual(episode.heading.name, "Silver Lake")
        XCTAssertEqual(episode.heading.episode, "Episode 4")
        let movie = try fixture("Silver Lake · Episode Zero")
        XCTAssertNil(movie.heading.episode)
        XCTAssertEqual(movie.heading.name, "Silver Lake · Episode Zero")
    }

    func testTimelineStaysOnScreen() {
        XCTAssertEqual(StreamTimeline.fraction(720, of: 1440), 0.5)
        XCTAssertEqual(StreamTimeline.fraction(-5, of: 1440), 0)
        XCTAssertEqual(StreamTimeline.fraction(1500, of: 1440), 1)
        XCTAssertEqual(StreamTimeline.fraction(.nan, of: 1440), 0)
        XCTAssertEqual(StreamTimeline.fraction(0, of: 0), 0)
        XCTAssertEqual(StreamTimeline.fraction(70, of: .infinity), 0)
    }

    /// Render controls in the simulator on an entirely synthetic frame.
    func testPlayerWidths() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        defer { window.isHidden = true }
        for (name, width, height) in [("landscape", 1024, 768), ("portrait", 768, 1024), ("split", 390, 640)] {
            let size = CGSize(width: CGFloat(width), height: CGFloat(height))
            let model = try fixture(name == "split" ? "The Secret of the Silver Lake · Episode 4" : "Silver Lake · Episode 4")
            let preview = ZStack {
                Color.black
                LinearGradient(colors: [.indigo, .orange, .teal], startPoint: .topLeading, endPoint: .bottomTrailing)
                    .aspectRatio(16.0/9, contentMode: .fit)
                Text("It's a long way home.").font(.title3.bold()).shadow(radius: 2)
                    .offset(y: min(size.width*0.23, size.height*0.39))
                StreamControls(model: model, held: .constant(name == "portrait" ? 1152.0 : nil)) { _ in }
            }
            .preferredColorScheme(.dark)
            .frame(width: size.width, height: size.height)
            .ignoresSafeArea()
            let host = UIHostingController(rootView: preview)
            window.rootViewController = host
            window.isHidden = false
            try await Task.sleep(for: .milliseconds(600))
            let frame = CGRect(x: (host.view.bounds.width - size.width)/2, y: (host.view.bounds.height - size.height)/2,
                               width: size.width, height: size.height)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
                context.cgContext.translateBy(x: -frame.minX, y: -frame.minY)
                host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
            }
            let encoded = try XCTUnwrap(image.jpegData(compressionQuality: 0.78)).base64EncodedString()
            for offset in stride(from: 0, to: encoded.count, by: 2600) {
                let a = encoded.index(encoded.startIndex, offsetBy: offset)
                let b = encoded.index(a, offsetBy: min(encoded.count - offset, 2600))
                print("PVIEW_\(name)_\(offset)_\(encoded[a..<b])")
            }
            XCTAssertEqual(image.size, size)
        }
    }
}

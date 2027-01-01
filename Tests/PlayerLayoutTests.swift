import SwiftUI
import XCTest
@testable import PoyoTV

@MainActor
final class PlayerLayoutTests: XCTestCase {
    private func fixture(_ title: String = "Silver Lake · Episode 4") throws -> StreamControls.Model {
        let data = Data(#"{"id":"sample","status":"ready","message":"Ready","audio":[{"id":1,"label":"Japanese"}],"subtitles":[{"id":2,"label":"English · ASS"}],"audioID":1,"subtitleID":2,"start":600,"duration":1440}"#.utf8)
        let stream = try JSONDecoder().decode(StreamAPI.Playback.self, from: data)
        return StreamControls.Model(title: title, stream: stream, time: 754, length: 1440, buffered: 723...863,
                                    ready: true, canSeek: true, waiting: false, playing: true, filling: false, floating: false,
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

    func testTracksCanBeChosenWhereverTheyAreKnown() throws {
        XCTAssertTrue(try fixture().hasTracks)
        XCTAssertFalse(StreamControls.Model.preparing("Silver Lake").hasTracks)
        XCTAssertFalse(StreamControls.Model.preparing("Silver Lake").canSeek)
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
                Text("It's a long way home.").font(.title3.bold()).foregroundStyle(.white).shadow(color: .black, radius: 2, y: 1)
                    .offset(y: min(size.width*0.23, size.height*0.39))
                StreamControls(model: model, held: .constant(name == "portrait" ? 1152.0 : nil)) { _ in }
                SkipButton(part: SkipPart(kind: .opening, start: 700, end: 790)) {}
                    .padding(.trailing, 28).padding(.bottom, 84)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            }
            .preferredColorScheme(.dark)
            .frame(width: size.width, height: size.height)
            .ignoresSafeArea()
            let host = UIHostingController(rootView: preview)
            let container = UIViewController()
            window.rootViewController = container
            window.isHidden = false
            container.addChild(host)
            let screen = container.view.bounds
            host.view.bounds = CGRect(origin: .zero, size: size)
            host.view.center = CGPoint(x: screen.midX, y: screen.midY)
            // Keep the whole test surface visible on a portrait simulator, including a landscape layout.
            let scale = min(1, screen.width / size.width, screen.height / size.height)
            host.view.transform = CGAffineTransform(scaleX: scale, y: scale)
            container.view.addSubview(host.view)
            host.didMove(toParent: container)
            host.view.setNeedsLayout()
            host.view.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(600))
            XCTAssertEqual(host.view.bounds.width, size.width, accuracy: 1)
            XCTAssertEqual(host.view.bounds.height, size.height, accuracy: 1)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let image = UIGraphicsImageRenderer(size: size, format: format).image { _ in
                _ = host.view.drawHierarchy(in: CGRect(origin: .zero, size: size), afterScreenUpdates: true)
            }
            let snapshot = XCTAttachment(image: image)
            snapshot.name = "Player · " + name
            snapshot.lifetime = .keepAlways
            add(snapshot)
            XCTAssertEqual(image.size, size)
        }
    }
}

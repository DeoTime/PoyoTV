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


    /// A synthetic wide video frame keeps these screenshots independent of the user's library.
    private var testFrame: some View {
        Canvas { context, size in
            let w = size.width, h = size.height
            func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * w, y: y * h) }
            func tone(_ r: Double, _ g: Double, _ b: Double) -> Color {
                Color(red: r / 255, green: g / 255, blue: b / 255)
            }
            func sky(_ from: CGFloat, _ to: CGFloat, _ colors: [Color]) {
                context.fill(Path(CGRect(x: 0, y: h * from, width: w, height: h * (to - from))),
                             with: .linearGradient(Gradient(colors: colors), startPoint: p(0, from), endPoint: p(0, to)))
            }
            func ridge(_ points: [(CGFloat, CGFloat)], _ color: Color) {
                var path = Path()
                path.move(to: p(points[0].0, points[0].1))
                for pair in points.dropFirst() { path.addLine(to: p(pair.0, pair.1)) }
                path.closeSubpath()
                context.fill(path, with: .color(color))
            }
            sky(0, 0.61, [tone(32, 40, 86), tone(102, 103, 159), tone(245, 148, 145), tone(255, 207, 138)])
            let radius = 0.068 * h
            let sun = CGRect(x: w * 0.69 - radius, y: h * 0.35 - radius, width: radius * 2, height: radius * 2)
            context.fill(Path(ellipseIn: sun), with: .color(tone(255, 237, 180)))
            for n in 0..<60 {
                let x = CGFloat((n * 89) % 113) / 113
                let y = CGFloat((n * n + 5) % 49) / 196
                context.fill(Path(ellipseIn: CGRect(origin: p(x, y), size: CGSize(width: 2, height: 2))), with: .color(.white.opacity(0.55)))
            }
            ridge([(0,0.61),(0,0.43),(0.12,0.29),(0.28,0.51),(0.4,0.39),(0.52,0.5),(0.64,0.53),(0.74,0.45),(0.8,0.5),(0.89,0.31),(1,0.4),(1,0.61)],tone(107,84,133))
            ridge([(0,0.62),(0,0.28),(0.14,0.45),(0.21,0.47),(0.29,0.55),(0.45,0.58),(0.52,0.62)],tone(51,52,100))
            ridge([(0.62,0.62),(0.78,0.55),(0.92,0.37),(1,0.29),(1,0.62)],tone(55,54,104))
            sky(0.61,1,[tone(226,144,151),tone(108,102,160),tone(43,51,99)])
            for n in 0..<46 {
                let k = CGFloat(n)
                let x = 0.69 + 0.023 * sin(k * 1.6)
                let y = 0.615 + k * 0.0063
                let length = w * (0.01 + 0.075 * abs(cos(k * 2.8))) * (1 - k / 64)
                context.fill(Path(CGRect(x: x * w - length / 2, y: y * h, width: length, height: 1.4)), with: .color(tone(255,219,164).opacity(0.7)))
            }
            ridge([(0,1),(0,0.57),(0.1,0.65),(0.26,0.72),(0.32,0.8),(0.19,0.85),(0.38,0.93),(0.42,1)],tone(25,29,62))
            ridge([(0.72,1),(0.8,0.86),(0.98,0.79),(1,0.75),(1,1)],tone(20,26,51))
            for n in 0..<28 {
                let a = CGFloat(n), x = 0.012 * a, y = 0.63 + x * 0.7
                let size = (0.12 + 0.25 * abs(sin(a * 1.3))) * (1 - 2.3 * x)
                for i in 0..<5 {
                    let top = y - size + CGFloat(i) * size * 0.15, half = size * (0.036 + 0.018 * CGFloat(i))
                    ridge([(x,top),(x-half,top+size*0.43),(x+half,top+size*0.43)],tone(25,29,62))
                }
            }
        }
        .aspectRatio(16.0/9, contentMode: .fit)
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
                testFrame
                Text("It's a long way home.").font(.title3.bold()).foregroundStyle(.white).shadow(color: .black, radius: 2, y: 1)
                    .offset(y: min(size.width*0.23, size.height*0.39))
                StreamControls(model: model, held: .constant(name == "portrait" ? 1152.0 : nil)) { _ in }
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
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
                host.view.drawHierarchy(in: CGRect(origin: .zero, size: size), afterScreenUpdates: true)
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

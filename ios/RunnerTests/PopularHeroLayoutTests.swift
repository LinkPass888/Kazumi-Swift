import SwiftUI
import Testing
import UIKit
@testable import Runner

@MainActor
struct PopularHeroLayoutTests {
    @Test("实际轮播尺寸在 399/400/559/560pt 切档，与卡宽无关")
    func actualHeightBreakpoints() throws {
        let cases: [(Int, PopularHeroTier)] = [(399, .compact), (400, .regular), (559, .regular), (560, .expanded)]
        for width in [CGFloat(300), 620] {
            for (height, tier) in cases {
                let size = CGSize(width: width, height: CGFloat(height))
                let render = try snapshot(hero(size: size))
                #expect(render.height == height)
                #expect(render.width == Int(width))
                #expect(PopularHeroTier(height: CGFloat(render.height)) == tier)
            }
        }
    }

    @Test("短宽窗不溢出，双栏保持原卡宽和货架宽")
    func viewportBudgets() throws {
        let short = PopularScreen.FeedLayout(size: CGSize(width: 600, height: 234))
        #expect(short.mode == .narrow)
        #expect(short.heroSize == CGSize(width: 568, height: 222))
        #expect(short.shelfWidth == 600)
        let rendered = try snapshot(hero(size: short.heroSize, type: .accessibility5))
        #expect(rendered.height == 222)

        let columns = PopularScreen.FeedLayout(size: CGSize(width: 1024, height: 700))
        #expect(columns.mode == .columns)
        #expect(columns.heroSize == CGSize(width: 322, height: 684))
        #expect(columns.shelfWidth == 646)
        let wide = PopularScreen.FeedLayout(size: CGSize(width: 768, height: 900))
        #expect(wide.mode == .wideStack)
        #expect(wide.heroSize.width == 736)
        #expect(wide.shelfWidth == 768)
    }

    @Test("按实测占高分配，收掉超长简介后仍保留播放热区和海报")
    func measuredHeightBudget() {
        let full = PopularHeroLayout.allocate(height: 560, heading: 50, actions: 56) { budget in
            min(148, budget)
        }
        #expect(full.details == 148)
        #expect(full.artwork == 306)
        let smaller = PopularHeroLayout.allocate(height: 560, heading: 50, actions: 56) { _ in 60 }
        #expect(smaller.artwork == 380) // 394pt 的余量受全档统一的海报上限约束。
        let accessible = PopularHeroLayout.allocate(height: 222, heading: 140, actions: 56) { budget in
            #expect(budget == 0)
            return 0
        }
        #expect(accessible.actions == 56)
        #expect(accessible.heading == 122)
        #expect(accessible.artwork == 44)
        #expect(accessible.details == 0)
    }

    @Test("标题、按钮高度相同时，无简介的海报在两个档位分界都不倒缩")
    func artworkDoesNotShrinkAtTierBoundaries() {
        func artworkHeight(at height: CGFloat) -> CGFloat {
            PopularHeroLayout.allocate(height: height, heading: 60, actions: 48) { _ in 0 }.artwork
        }

        #expect(artworkHeight(at: 399) == 291)
        #expect(artworkHeight(at: 400) == 292)
        #expect(artworkHeight(at: 559) == 380)
        #expect(artworkHeight(at: 560) == 380)
    }

    @Test("实际动态字体排版给播放留位；字号增大时海报用剩余高度")
    func dynamicTypeAndPlaybackFootprint() throws {
        let size = CGSize(width: 300, height: 240)
        func layout(_ type: DynamicTypeSize) -> some View {
            PopularHeroLayout(size: size) {
                Color(red: 1, green: 0, blue: 0)
                Text("标题和评分 9.5")
                    .font(.title3.bold())
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Color.clear.frame(height: 0)
                PopularHeroPlayButton(poster: Self.poster)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(Color(red: 0, green: 0, blue: 1))
            }
            .dynamicTypeSize(type)
        }
        let normal = try snapshot(layout(.large))
        let accessible = try snapshot(layout(.accessibility5))
        let normalArt = try rows(in: normal, x: 2, matching: .red)
        let accessibleArt = try rows(in: accessible, x: 2, matching: .red)
        #expect(accessibleArt.count > 0)
        #expect(accessibleArt.count < normalArt.count)
        // 在按钮自身内容外采样它的占用行，检查它位于海报下方且没有被推出卡片。
        for image in [normal, accessible] {
            let art = try rows(in: image, x: 2, matching: .red)
            let actions = try rows(in: image, x: 2, matching: .blue)
            #expect(actions.count >= 44)
            #expect((actions.first ?? 0) > (art.last ?? image.height))
            #expect(actions.last == image.height - 1)
        }
    }

    @Test("真实竖图与横图的四个角都完整落在居中等比海报里")
    func artworkFitsBothOrientations() throws {
        let viewport = CGSize(width: 320, height: 240)
        let colors: [Ink] = [.red, .green, .blue, .yellow]
        for original in [CGSize(width: 90, height: 160), CGSize(width: 160, height: 90)] {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = true
            let cover = UIGraphicsImageRenderer(size: original, format: format).image { context in
                for (index, color) in colors.enumerated() {
                    context.cgContext.setFillColor(color.uiColor.cgColor)
                    context.fill(CGRect(x: CGFloat(index % 2) * original.width / 2,
                                        y: CGFloat(index / 2) * original.height / 2,
                                        width: original.width / 2, height: original.height / 2))
                }
            }
            let render = try snapshot(PopularHeroArtwork(image: cover, size: viewport).background(Color.black))
            let scale = min(320 / original.width, 228 / original.height)
            let x = (viewport.width - original.width * scale) / 2
            let y = (viewport.height - original.height * scale) / 2
            let left = Int(x) + 6, right = Int(viewport.width - x) - 7
            let top = Int(y) + 6, bottom = Int(viewport.height - y) - 7
            for (point, color) in zip([(left, top), (right, top), (left, bottom), (right, bottom)], colors) {
                #expect(try pixel(render, x: point.0, y: point.1).matches(color))
            }
            // 留白必须是居中的两对边，不允许 fill 或拉伸到整个矩形。
            if original.width < original.height {
                for sx in [Int(x) - 5, Int(viewport.width - x) + 4] {
                    #expect(try pixel(render, x: sx, y: 120).matches(.black))
                }
            } else {
                for sy in [Int(y) - 5, Int(viewport.height - y) + 4] {
                    #expect(try pixel(render, x: 160, y: sy).matches(.black))
                }
            }
        }
    }

    @Test("真实轮播的超宽海报在卡片两侧保留原图边缘像素")
    func wideArtworkReachesBothCardEdges() throws {
        let size = CGSize(width: 320, height: 488)
        let original = CGSize(width: 640, height: 80)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let cover = UIGraphicsImageRenderer(size: original, format: format).image { context in
            context.cgContext.setFillColor(Ink.green.uiColor.cgColor)
            context.fill(CGRect(origin: .zero, size: original))
            context.cgContext.setFillColor(Ink.red.uiColor.cgColor)
            context.fill(CGRect(x: 0, y: 0, width: 8, height: original.height))
            context.cgContext.setFillColor(Ink.blue.uiColor.cgColor)
            context.fill(CGRect(x: original.width - 8, y: 0, width: 8, height: original.height))
        }

        let render = try snapshot(hero(size: size, initialImage: cover))
        let imageRows = try rows(in: render, x: render.width / 2, matching: .green)
        #expect(abs(imageRows.count - 40) <= 1) // 等比缩到 320pt 宽后应高 40pt。
        let top = try #require(imageRows.first)
        let bottom = try #require(imageRows.last)
        for y in [top + 1, bottom - 1] {
            #expect(try pixel(render, x: 1, y: y).matches(.red))
            #expect(try pixel(render, x: render.width - 2, y: y).matches(.blue))
        }
    }

    @Test("只有余量充足的 expanded 档才渲染简介第四行")
    func summaryLastLineVisibility() throws {
        let firstThreeLines = "First line\nSecond line\nThird line"
        let first = firstThreeLines + "\nMMMMMMMM"
        let second = firstThreeLines + "\nWWWWWWWW"
        func render(_ summary: String, at height: CGFloat) throws -> Data {
            var poster = Self.poster
            poster.summary = summary
            let image = try snapshot(hero(size: CGSize(width: 320, height: height), items: [poster]))
            return try #require(image.dataProvider?.data) as Data
        }

        let compact = try render(first, at: 399)
        #expect(try render(second, at: 399) == compact)
        let regular = try render(first, at: 559)
        #expect(try render(second, at: 559) == regular)
        #expect(try render("", at: 559) != regular) // regular 并非把简介全部隐藏。
        let expanded = try render(first, at: 720)
        #expect(try render(second, at: 720) != expanded)
    }

    @Test("骨架和空 URL 占位都能离线渲染，加载不改变卡片尺寸")
    func placeholders() throws {
        let size = CGSize(width: 358, height: 488)
        let artworkSize = CGSize(width: 90, height: 160)
        let image = UIGraphicsImageRenderer(size: artworkSize).image { context in
            context.cgContext.setFillColor(UIColor.red.cgColor)
            context.fill(CGRect(origin: .zero, size: artworkSize))
        }
        let cases: [(items: [PopularPoster], artwork: UIImage?)] = [([], nil), ([Self.poster], nil), ([Self.poster], image)]
        for (items, artwork) in cases {
            let render = try snapshot(hero(size: size, items: items, initialImage: artwork))
            #expect(render.width == 358)
            #expect(render.height == 488)
            let centerOfArtwork = try pixel(render, x: 179, y: 160)
            #expect(centerOfArtwork.matches(.red) == (artwork != nil))
        }
    }

    private static let poster = PopularPoster(
        id: 10, name: "示例番剧的完整标题", summary: "这是一段简介，可在更高的轮播档位显示。",
        airDate: "2026-10-01", rating: 9.5, totalEpisodes: 12
    )

    private func hero(size: CGSize, items: [PopularPoster]? = nil, type: DynamicTypeSize = .large,
                      initialImage: UIImage? = nil) -> some View {
        let items = items ?? [Self.poster]
        return PopularHero(items: items, size: size, initialImage: initialImage, selectedID: .constant(items.first?.id))
            .environment(AppRouter())
            .environment(\.colorScheme, .light)
            .dynamicTypeSize(type)
    }

    private func snapshot<Content: View>(_ content: Content) throws -> CGImage {
        let renderer = ImageRenderer(content: content)
        renderer.scale = 1
        return try #require(renderer.cgImage)
    }

    private enum Ink {
        case red, green, blue, yellow, black

        var uiColor: UIColor {
            switch self {
            case .red: .red
            case .green: .green
            case .blue: .blue
            case .yellow: .yellow
            case .black: .black
            }
        }
    }

    private struct Pixel {
        let red: UInt8
        let green: UInt8
        let blue: UInt8

        func matches(_ ink: Ink) -> Bool {
            switch ink {
            case .red: red > 210 && green < 45 && blue < 45
            case .green: green > 180 && red < 65 && blue < 65
            case .blue: blue > 210 && red < 45 && green < 45
            case .yellow: red > 210 && green > 210 && blue < 45
            case .black: red < 20 && green < 20 && blue < 20
            }
        }
    }

    private func rows(in image: CGImage, x: Int, matching ink: Ink) throws -> [Int] {
        try (0..<image.height).filter { try pixel(image, x: x, y: $0).matches(ink) }
    }

    private func pixel(_ image: CGImage, x: Int, y: Int) throws -> Pixel {
        let sample = try #require(image.cropping(to: CGRect(x: CGFloat(x), y: CGFloat(y), width: 1, height: 1)))
        var bytes = [UInt8](repeating: 0, count: 4)
        try bytes.withUnsafeMutableBytes { buffer in
            let context = try #require(CGContext(
                data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            context.draw(sample, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        return Pixel(red: bytes[0], green: bytes[1], blue: bytes[2])
    }
}

import SwiftUI
import Testing
import UIKit
@testable import Runner

@MainActor
struct PopularHeroLayoutTests {
    @Test("沿用 b7b4f55c 的封面尺寸，各档排列不变")
    func viewportModes() {
        let cases: [(CGSize, CGFloat, PopularHero.Arrangement)] = [
            (CGSize(width: 390, height: 720), 502, .portrait),
            (CGSize(width: 390, height: 800), 560, .portrait),
            (CGSize(width: 600, height: 360), 142, .fixedVertical(height: 142)),
            (CGSize(width: 700, height: 900), 504, .horizontal),
            (CGSize(width: 1024, height: 700), 546, .fixedVertical(height: 684)),
        ]
        for (viewport, base, arrangement) in cases {
            let layout = PopularScreen.FeedLayout(size: viewport)
            #expect(layout.coverSize.height == base)
            #expect(layout.heroArrangement == arrangement)
        }
    }

    @Test("竖屏整卡只和封面同高，信息、字号与加载态都不改变高度")
    func portraitFootprint() {
        let layout = PopularScreen.FeedLayout(size: CGSize(width: 390, height: 720))
        let short = PopularPoster(id: 1, name: "短标题")
        let full = PopularPoster(id: 2, name: String(repeating: "换行标题", count: 5),
                                 summary: String(repeating: "简介内容。", count: 12), rating: 8.5)
        // 加载态与有内容的卡片都必须固定在这一高度。
        for items in [[], [short], [full, short]] {
            for type in [DynamicTypeSize.large, .accessibility3] {
                let measured = height(items, type, .portrait,
                                      width: layout.cardWidth, cover: layout.coverSize)
                #expect(measured == layout.coverSize.height)
            }
        }
        // 横排/双栏继续保持原有高度。
        #expect(height([full], .accessibility3, .fixedVertical(height: 300),
                       width: layout.cardWidth, cover: layout.coverSize) == 300)
        #expect(height([short], .large, .horizontal, width: 680,
                       cover: CGSize(width: 300, height: 240)) == 240)
    }

    @Test("亮色真实海报：上部亮、底部两侧与中间同暗，圆角外是页面白色")
    func lowerCorners() throws {
        let layout = PopularScreen.FeedLayout(size: CGSize(width: 390, height: 720))
        let width = Int(layout.cardWidth)
        let height = Int(layout.coverSize.height)
        let size = CGSize(width: width, height: height)
        let image = Self.whiteImage(size: size)
        let cases: [(items: [PopularPoster], art: UIImage?)] = [
            (items: [PopularPoster(id: 10, name: "亮色海报", imageURL: "hero-test-white")], art: image),
            (items: [], art: nil),
            (items: [PopularPoster(id: 11, name: "无封面")], art: nil),
        ]
        for (items, art) in cases {
            let hero = PopularHero(
                items: items, coverSize: layout.coverSize, cardWidth: layout.cardWidth,
                arrangement: .portrait, initialImage: art,
                selectedID: .constant(items.first?.id)
            )
            let renderer = ImageRenderer(content: hero.environment(AppRouter())
                .environment(\.colorScheme, .light)
                .background(Color.white))
            renderer.scale = 1
            let rendered = try #require(renderer.cgImage)
            if art != nil {
                let upper = height / 3
                for x in [8, width / 2, width - 9] {
                    #expect(try gray(in: rendered, x: x, y: upper) > 240)
                }
            }
            let bottom = height - 12
            let center = try gray(in: rendered, x: width / 2, y: bottom)
            for x in [8, width - 9] {
                #expect(try gray(in: rendered, x: x, y: bottom) < 32)
                #expect(abs(Int(try gray(in: rendered, x: x, y: bottom)) - Int(center)) <= 8)
            }
            for edge in [0, width - 1] {
                #expect(try gray(in: rendered, x: edge, y: height - 1) > 240)
            }
        }
    }

    private static func whiteImage(size: CGSize) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format)
            .image { context in
                UIColor.white.setFill()
                context.fill(CGRect(origin: .zero, size: size))
            }
    }

    private func gray(in image: CGImage, x: Int, y: Int) throws -> UInt8 {
        let pixel = try #require(image.cropping(to: CGRect(x: CGFloat(x), y: CGFloat(y), width: 1, height: 1)))
        var value: UInt8 = 0
        try withUnsafeMutableBytes(of: &value) { bytes in
            let context = try #require(CGContext(data: bytes.baseAddress, width: 1, height: 1, bitsPerComponent: 8,
                                                 bytesPerRow: 1, space: CGColorSpaceCreateDeviceGray(),
                                                 bitmapInfo: CGImageAlphaInfo.none.rawValue))
            context.draw(pixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        return value
    }

    private func height(_ items: [PopularPoster], _ type: DynamicTypeSize, _ arrangement: PopularHero.Arrangement,
                        width: CGFloat, cover: CGSize) -> CGFloat {
        let hero = PopularHero(items: items, coverSize: cover, cardWidth: width,
                               arrangement: arrangement, selectedID: .constant(items.first?.id))
            .environment(AppRouter())
            .dynamicTypeSize(type)
            .fixedSize(horizontal: false, vertical: true)
        let host = UIHostingController(rootView: hero)
        host.safeAreaRegions = []
        return host.sizeThatFits(in: CGSize(width: width, height: 10_000)).height
    }
}

import SwiftUI
import Testing
import UIKit
@testable import Runner

@MainActor
struct PopularHeroLayoutTests {
    @Test("只在窄窗竖屏加回信息区，当前封面基高不变")
    func viewportModes() {
        let cases: [(CGSize, CGFloat, PopularHero.Arrangement)] = [
            (CGSize(width: 390, height: 720), 502, .portrait), // 可用空间先于上限生效
            (CGSize(width: 390, height: 800), 560, .portrait), // 上限先生效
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

    @Test("首帧：骨架保留 112pt，有数据则加上同宽信息区实际排版高度")
    func portraitFootprint() {
        let layout = PopularScreen.FeedLayout(size: CGSize(width: 390, height: 720))
        let base = layout.coverSize.height
        let width = layout.cardWidth
        let short = PopularPoster(id: 1, name: "短标题")
        let full = PopularPoster(id: 2, name: String(repeating: "换行标题", count: 5),
                                 summary: String(repeating: "简介内容。", count: 12), rating: 8.5)
        func portrait(_ items: [PopularPoster], _ type: DynamicTypeSize) -> CGFloat {
            height(items, type, .portrait, width: width, cover: layout.coverSize)
        }

        #expect(portrait([], .large) == base + 112)
        #expect(portrait([short], .large) < base + 112)
        for items in [[short], [full, short]] {
            for type in [DynamicTypeSize.large, .accessibility3] {
                // 横排仍是独立信息区。给旁边的图 1×1pt，保持文字可用宽度完全相同，
                // 得到系统排版的参照高度，而不是在测试中猜测字体行高。
                let info = height(items, type, .horizontal, width: width + 1, cover: CGSize(width: 1, height: 1))
                #expect(abs(portrait(items, type) - (base + info)) < 1)
            }
        }
        #expect(portrait([full, short], .accessibility3) > portrait([full, short], .large))
        #expect(height([full], .accessibility3, .fixedVertical(height: 300), width: width, cover: layout.coverSize) == 300)
        #expect(height([short], .large, .horizontal, width: 680, cover: CGSize(width: 300, height: 240)) == 240)
    }

    @Test("浅色页：加载和缺图时两侧圆角内为深色，圆角外仍是页面底色")
    func lowerCorners() throws {
        let layout = PopularScreen.FeedLayout(size: CGSize(width: 390, height: 720))
        for items in [[], [PopularPoster(id: 1, name: "无封面")]] {
            let hero = PopularHero(items: items, coverSize: layout.coverSize, cardWidth: layout.cardWidth,
                                   arrangement: .portrait, selectedID: .constant(items.first?.id))
                .environment(AppRouter())
                .environment(\.colorScheme, .light)
                .background(Color.white)
            let renderer = ImageRenderer(content: hero)
            renderer.scale = 1
            let image = try #require(renderer.cgImage)
            for inset in [20, image.width - 21] {
                #expect(try gray(in: image, x: inset, y: image.height - 5) < 32)
            }
            for edge in [0, image.width - 1] {
                #expect(try gray(in: image, x: edge, y: image.height - 1) > 240)
            }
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
        host.safeAreaRegions = [] // width 和 cover 来自已经扣过安全区的布局。
        return host.sizeThatFits(in: CGSize(width: width, height: 10_000)).height
    }
}

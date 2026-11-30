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
        #expect(columns.heroSize == CGSize(width: 322, height: 700))
        #expect(columns.shelfWidth == 646)
        let wide = PopularScreen.FeedLayout(size: CGSize(width: 768, height: 900))
        #expect(wide.mode == .wideStack)
        #expect(wide.heroSize.width == 736)
        #expect(wide.shelfWidth == 768)
    }

    @Test("横屏分栏把按钮下的 16pt 底垫还给卡片，单栏与短窗仍保留原有留白")
    func landscapeColumnsReclaimBottomPadding() throws {
        for size in [CGSize(width: 744, height: 300), CGSize(width: 1024, height: 700)] {
            let layout = PopularScreen.FeedLayout(size: size)
            #expect(layout.mode == .columns)
            // 观察值 = 卡片高度 + 外层底垫；底垫去掉后按钮下缘就是可用区底边。
            #expect(layout.heroSize.height == size.height)
            #expect(layout.heroSize.height + 16 > size.height)
            let heights = PopularHeroLayout.allocate(
                height: layout.heroSize.height, heading: 60, actions: 44
            ) { $0 }
            #expect(heights.artwork + heights.heading + heights.details + heights.actions == size.height)
        }
        let narrow = PopularScreen.FeedLayout(size: CGSize(width: 600, height: 234))
        #expect(narrow.mode == .narrow)
        #expect(narrow.heroSize == CGSize(width: 568, height: 222)) // 单栏仍只扣 12pt。
    }

    @Test("竖屏窄单栏海报视口铺到真实边缘，正文信息区仍在原 Hero 尺寸内")
    func narrowPosterViewportUsesDrawableWidth() {
        let safe = PopularScreen.FeedLayout(
            size: CGSize(width: 390, height: 488),
            posterViewportWidth: 390,
            posterViewportOffsetX: -16
        )
        #expect(safe.mode == .narrow)
        #expect(safe.heroSize == CGSize(width: 358, height: 182))
        #expect(safe.posterViewportWidth == 390)
        #expect(safe.posterViewportOffsetX == -16)
        let columns = PopularScreen.FeedLayout(
            size: CGSize(width: 744, height: 240),
            posterViewportWidth: 752,
            posterViewportOffsetX: -28
        )
        #expect(columns.mode == .columns)
        #expect(columns.heroSize == CGSize(width: 220, height: 240))
        #expect(columns.posterViewportWidth == 752)
        #expect(columns.posterViewportOffsetX == -28)
    }

    @Test("首屏与循环分页：初始真页在中间组、缓冲首尾、标题跟随当前页")
    func paginationFollowsMain() {
        let ids = [10, 11, 12]
        let pages = PopularHeroCarousel.pages(for: ids)
        let firstReal = PopularHeroCarousel.firstRealPage(in: ids)
        #expect(pages[firstReal].posterID == 10)
        #expect(pages[firstReal + 1].posterID == 11)
        // 首尾是完整缓冲组，不是单张克隆；任一端都还能继续翻页。
        #expect(pages.first?.posterID == 10)
        #expect(pages.last?.posterID == 12)
        #expect(pages.count > ids.count * 4)
        // 标题由 pages[pageIndex].posterID 驱动；归位到中间组同海报后仍一致。
        #expect(PopularHeroCarousel.centeredPage(for: firstReal - 1, in: ids) == firstReal + 2)
        #expect(pages[firstReal + 2].posterID == 12)
    }

    @Test("倒影的可见底边只由卡高与保留比例决定，布局按它留空间")
    func reflectionBottomMatchesLayoutReserve() {
        for height: CGFloat in [40, 120, 288] {
            let reflection = PopularHeroReflection(
                artwork: PopularHeroArtwork(image: nil, size: CGSize(width: 60, height: 80)),
                width: 120, height: height
            )
            let expected = height + PopularHeroCarousel.reflectionGap + height * PopularHeroCarousel.reflectionFraction
            #expect(reflection.bottom == expected)
            // 槽高正好等于卡高（最紧的横屏分栏）时，布局留出的空间就是整段倒影。
            let space = PopularHeroCarousel.reflectionSpace(artworkHeight: height, slotHeight: height)
            #expect(height + space == reflection.bottom)
        }
    }

    @Test("按实测占高分配，收掉超长简介后仍保留播放热区和海报")
    func measuredHeightBudget() {
        let full = PopularHeroLayout.allocate(height: 560, heading: 50, detailsReserve: 148, actions: 56) { budget in
            min(148, budget)
        }
        #expect(full.details == 148)
        #expect(full.artwork == 306)
        #expect(full.details == 560 - full.artwork - full.heading - full.actions)
        let smaller = PopularHeroLayout.allocate(height: 560, heading: 50, detailsReserve: 60, actions: 56) { _ in 60 }
        #expect(smaller.artwork == 380) // 394pt 的余量受全档统一的海报上限约束。
        #expect(smaller.details == 74)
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

    @Test("单行变双行题名时封面不缩，增加的一行只吃掉简介预算")
    func titleGrowthOnlyConsumesSummary() {
        func layout(_ heading: CGFloat, _ fullSummary: CGFloat) -> PopularHeroLayout.Heights {
            PopularHeroLayout.allocate(height: 500, heading: heading, headingReserve: 72,
                                       detailsReserve: 51, actions: 44) { min(fullSummary, $0) }
        }
        let one = layout(50, 400), two = layout(72, 400)
        for test in [one, two, layout(50, 0), layout(50, 17), layout(72, 51)] {
            #expect(test.artwork == 333)
            #expect(test.actions == 44)
        }
        #expect(one.artwork + one.heading == 383)
        #expect(two.artwork + two.heading == 405)
        // 多行简介时详情吃满封面/标题之后到播放区之前的整条可用带。
        #expect(one.details == 73 && two.details == 51)
        #expect(one.artwork + one.heading + one.details + one.actions == 500)
        #expect(two.artwork + two.heading + two.details + two.actions == 500)
        // 空简介由详情视图自己不画内容，布局仍给它可用槽，但屏幕上不会留灰块。
        #expect(layout(50, 0).details == 73)
        for h: CGFloat in [399, 559] {
            func art(_ h: CGFloat) -> CGFloat {
                PopularHeroLayout.allocate(height: h, heading: 72, headingReserve: 72,
                    detailsReserve: PopularHeroLayout.summaryReserve(height: h, lineHeight: 18),
                    actions: 44) { $0 }.artwork
            }
            #expect(art(h + 1) >= art(h))
        }
    }

    @Test("封面和标题从顶边锚定，播放区贴底，简介填满到播放区且无空隙")
    func anchorsCoverTitleAndPlayback() throws {
        let size = CGSize(width: 320, height: 488)
        let layout = PopularHeroLayout(size: size, headingReserve: 80, detailsReserve: 100) {
            Color(red: 1, green: 0, blue: 0)
            Color(red: 0, green: 0, blue: 1).frame(height: 80)
            Color(red: 0, green: 1, blue: 0)
            Color(red: 1, green: 1, blue: 0).frame(height: 44)
        }
        let render = try snapshot(layout.frame(width: size.width, height: size.height))
        let art = try rows(in: render, x: 2, matching: .red)
        let heading = try rows(in: render, x: 2, matching: .blue)
        let details = try rows(in: render, x: 2, matching: .green)
        let actions = try rows(in: render, x: 2, matching: .yellow)

        #expect(art.first == 0)
        #expect(heading.first == (art.last ?? 0) + 1)
        #expect(details.first == (heading.last ?? 0) + 1)
        #expect(details.count == 100)
        #expect(actions.first == (details.last ?? 0) + 1)
        #expect(actions.last == render.height - 1)
    }

    @Test("大字号与短高度降级后仍保留标题和播放区，不给核心操作留下裁切")
    func dynamicTypeAndShortHeightKeepCoreActions() throws {
        let size = CGSize(width: 320, height: 240)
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
        for image in [normal, accessible] {
            let art = try rows(in: image, x: 2, matching: .red)
            let actions = try rows(in: image, x: 2, matching: .blue)
            #expect(actions.count >= 44)
            #expect((actions.first ?? 0) > (art.last ?? image.height))
            #expect(actions.last == image.height - 1)
        }
    }

    @Test("竖图与横图都居中等比显示，只在照片本身的四角露出页底")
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
            let render = try snapshot(PopularHeroArtwork(image: cover, size: viewport).background(pageBackground))
            let scale = min(320 / original.width, 228 / original.height)
            let x = (viewport.width - original.width * scale) / 2
            let y = (viewport.height - original.height * scale) / 2
            let left = Int(x.rounded(.up)), right = Int((viewport.width - x).rounded(.down)) - 1
            let top = Int(y.rounded(.up)), bottom = Int((viewport.height - y).rounded(.down)) - 1
            let corners = [(left, top, 1, 1), (right, top, -1, 1), (left, bottom, 1, -1), (right, bottom, -1, -1)]
            for ((cornerX, cornerY, dx, dy), color) in zip(corners, colors) {
                #expect(try pixel(render, x: cornerX + dx, y: cornerY + dy).matches(.magenta))
                #expect(try pixel(render, x: cornerX + 12 * dx, y: cornerY + 12 * dy).matches(color))
            }
            // 留白保持居中；竖图不拉宽，横图不拉高。
            if original.width < original.height {
                for sx in [left - 5, right + 5] {
                    #expect(try pixel(render, x: sx, y: 120).matches(.magenta))
                }
            } else {
                for sy in [top - 5, bottom + 5] {
                    #expect(try pixel(render, x: 160, y: sy).matches(.magenta))
                }
            }
        }
    }

    @Test("真实轮播的超宽海报在卡片两侧保留原图边缘像素，槽位内没有灰底")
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

        let render = try snapshot(hero(size: size, initialImage: cover).background(pageBackground))
        let imageRows = try rows(in: render, x: render.width / 2, matching: .green)
        #expect(abs(imageRows.count - 40) <= 1) // 等比缩到 320pt 宽后应高 40pt。
        let top = try #require(imageRows.first)
        let bottom = try #require(imageRows.last)
        let middle = (top + bottom) / 2
        #expect(try pixel(render, x: 1, y: middle).matches(.red))
        #expect(try pixel(render, x: render.width - 2, y: middle).matches(.blue))
        for y in [top + 1, bottom - 1] {
            #expect(try pixel(render, x: 1, y: y).matches(.magenta))
            #expect(try pixel(render, x: render.width - 2, y: y).matches(.magenta))
        }
        // 图外的轮播卡片区域保持透明，不再有灰色整卡。
        #expect(try pixel(render, x: 48, y: 2).matches(.magenta))
    }

    @Test("占位的圆角也裁在可见矩形上，而不是整个槽位")
    func placeholderRoundsVisibleBounds() throws {
        let viewport = CGSize(width: 320, height: 240)
        let artwork = PopularHeroArtwork(image: nil, size: viewport, isLoading: true)
            .environment(\.colorScheme, .light)
        let render = try snapshot(artwork.background(pageBackground))
        // 152×228 的居中占位从 (84, 6) 开始。
        #expect(try pixel(render, x: 85, y: 7).matches(.magenta))
        #expect(try !pixel(render, x: 96, y: 18).matches(.magenta))
        #expect(try !pixel(render, x: 85, y: 120).matches(.magenta))
    }

    @Test("Hero 元数据按评分、年份、已有集数拼接，并且缺项不留分隔符")
    func metadataFormatsPresentFields() {
        let locale = Locale(identifier: "zh-Hans-CN")
        var poster = PopularPoster(id: 10, name: "示例", airDate: "2026-10-01", rating: 9.24, totalEpisodes: 12)
        let full = PopularHeroMetadata(poster: poster, locale: locale)
        #expect(full.visible == "★ 9.2 · 2026 · 12 集")
        #expect(full.spoken == "评分 9.2，2026，12 集")
        poster.airDate = "unknown"
        #expect(PopularHeroMetadata(poster: poster, locale: locale).visible == "★ 9.2 · 12 集")
        poster.airDate = "2026-10-01"
        poster.totalEpisodes = 0
        #expect(PopularHeroMetadata(poster: poster, locale: locale).visible == "★ 9.2 · 2026")
    }

    @Test("Hero 缺评分时显示本地化的暂无评分")
    func metadataUsesMissingScoreCopy() {
        let locale = Locale(identifier: "zh-Hans-CN")
        var poster = PopularPoster(id: 10, name: "示例", airDate: "2026-10-01", totalEpisodes: 12)
        #expect(PopularHeroMetadata(poster: poster, locale: locale).visible == "暂无评分 · 2026 · 12 集")
        poster.airDate = ""
        poster.totalEpisodes = 0
        let missing = PopularHeroMetadata(poster: poster, locale: locale)
        #expect(missing.visible == "暂无评分")
        #expect(missing.spoken == missing.visible)
        poster.rating = .infinity
        #expect(PopularHeroMetadata(poster: poster, locale: locale).visible == "暂无评分")
    }

    @Test("年份和集数在三个档位的真实 Hero 中都可见", arguments: [399, 488, 720])
    func metadataRendersInEveryTier(height: Int) throws {
        let size = CGSize(width: 320, height: CGFloat(height))
        func render(_ poster: PopularPoster) throws -> Data {
            let image = try snapshot(hero(size: size, items: [poster]))
            return try #require(image.dataProvider?.data) as Data
        }

        let full = try render(Self.poster)
        var noYear = Self.poster
        noYear.airDate = ""
        #expect(try render(noYear) != full)
        var noEpisodes = Self.poster
        noEpisodes.totalEpisodes = 0
        #expect(try render(noEpisodes) != full)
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

    @Test("紧凑档单张与两张推荐的底部动作区一致，播放胶囊居中")
    func compactActionsStayCenteredWithoutPageDots() throws {
        let size = CGSize(width: 320, height: 300)
        let other = PopularPoster(id: Self.poster.id + 1, name: "另一条推荐")
        let single = try snapshot(hero(size: size, items: [Self.poster]).background(pageBackground))
        let multiple = try snapshot(hero(size: size, items: [Self.poster, other]).background(pageBackground))

        // 300pt 的紧凑档没有底部闲置，末 44pt 覆盖播放区；不比较上方海报带。
        func bottomPixels(_ image: CGImage) throws -> Data {
            let rect = CGRect(x: 0, y: CGFloat(image.height - 44), width: CGFloat(image.width), height: 44)
            let crop = try #require(image.cropping(to: rect))
            return try #require(UIImage(cgImage: crop).pngData())
        }
        #expect(try bottomPixels(single) == bottomPixels(multiple))

        let row = single.height - 22
        let capsule = try (0..<single.width).filter { try !pixel(single, x: $0, y: row).matches(.magenta) }
        let left = try #require(capsule.first)
        let right = single.width - 1 - (try #require(capsule.last))
        #expect(left > 0 && right > 0)
        #expect(abs(left - right) <= 1) // 容许 1px 的栅格化误差。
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

    @Test("简介阅读使用完整去空白文本，空简介不提供入口")
    func summaryReaderUsesCompleteText() {
        var poster = Self.poster
        let full = "第一段完整简介，包含标点。\n第二段继续，不能只给界面上的截断行。\n第三段仍然可读。"
        poster.summary = " \n\(full)\n\t "
        #expect(PopularHeroSummaryCopy.readableText(for: poster) == full)
        #expect(PopularHeroSummaryCopy.readableText(for: poster)?.contains("第二段") == true)
        poster.summary = " \n\t "
        #expect(PopularHeroSummaryCopy.readableText(for: poster) == nil)
        poster.summary = ""
        #expect(PopularHeroSummaryCopy.readableText(for: poster) == nil)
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

    private var pageBackground: Color { Color(uiColor: Ink.magenta.uiColor) }

    private enum Ink {
        case red, green, blue, yellow, magenta

        var uiColor: UIColor {
            switch self {
            case .red: .red
            case .green: .green
            case .blue: .blue
            case .yellow: .yellow
            case .magenta: .magenta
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
            case .magenta: red > 210 && green < 45 && blue > 210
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

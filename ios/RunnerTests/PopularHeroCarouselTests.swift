import SwiftUI
import Testing
@testable import Runner

@MainActor
struct PopularHeroCarouselTests {
    private typealias Carousel = PopularHeroCarousel

    @Test("居中卡片只扣一次留边，两侧各有 12pt 间隙和 6pt 可见卡面", arguments: [242, 320, 358, 390, 568, 744])
    func centeredCards(viewportWidth: Int) {
        let width = CGFloat(viewportWidth)
        let viewport = CGRect(x: 0, y: 0, width: width, height: 100)
        let card = CGRect(x: Carousel.inset, y: 0, width: Carousel.cardWidth(in: width), height: 100)
        let stride = card.width + Carousel.spacing
        let left = card.offsetBy(dx: -stride, dy: 0)
        let right = card.offsetBy(dx: stride, dy: 0)

        #expect(card.width == width - 36)
        #expect(card.midX == viewport.midX)
        #expect(card.minX - left.maxX == 12)
        #expect(right.minX - card.maxX == 12)
        #expect(viewport.intersection(left).width == 6)
        #expect(viewport.intersection(right).width == 6)
    }

    @Test("旋转或调整窗口宽度后仍按卡片加间距选中实际落点", arguments: [242, 320, 568, 744])
    func settledSelection(viewportWidth: Int) {
        let width = CGFloat(viewportWidth)
        let stride = width - 36 + 12
        for index in 0..<9 {
            for fraction: CGFloat in [-0.49, 0, 0.49] {
                let offset = (CGFloat(index) + fraction) * stride
                #expect(Carousel.settledIndex(offsetFromStart: offset, viewportWidth: width, count: 9) == index)
            }
        }
        #expect(Carousel.settledIndex(offsetFromStart: .infinity, viewportWidth: width, count: 9) == nil)
        #expect(Carousel.settledIndex(offsetFromStart: 0, viewportWidth: width, count: 0) == nil)
    }

    @Test("两端回到原卡前后，中间及两侧可见卡始终对应同一组番剧", arguments: [2, 3, 4, 5])
    func neighborsSurviveLoop(count: Int) throws {
        let ids = (1...count).map { $0 * 17 }
        let pages = Carousel.pages(for: ids)
        #expect(Set(pages.map(\.id)).count == pages.count)
        #expect(pages.filter { !$0.id.isClone }.map(\.id.posterID) == ids)
        for page in pages {
            #expect(ids[page.posterIndex] == page.id.posterID)
        }

        let first = try #require(ids.first)
        let last = try #require(ids.last)
        let pairs: [(Carousel.PageID, Carousel.PageID)] = [
            (.leadingClone(last), .original(last)),
            (.trailingClone(first), .original(first))
        ]
        func neighborhood(_ id: Carousel.PageID) throws -> [Int] {
            let index = try #require(pages.firstIndex { $0.id == id })
            let before = try #require(pages.indices.contains(index - 1) ? pages[index - 1] : nil)
            let after = try #require(pages.indices.contains(index + 1) ? pages[index + 1] : nil)
            return [before.id.posterID, pages[index].id.posterID, after.id.posterID]
        }
        for (clone, original) in pairs {
            let before = try neighborhood(clone)
            let after = try neighborhood(original)
            #expect(before == after)
        }
    }

    @Test("单张和空列表不造邻卡，减弱动态效果不缩放")
    func staticAndReducedMotion() {
        #expect(Carousel.pages(for: []).isEmpty)
        #expect(Carousel.pages(for: [42]).map(\.id) == [.original(42)])
        #expect(Carousel.cardWidth(in: 20) == 0)
        #expect(Carousel.artworkScale(isCentered: true, reduceMotion: false) == 1)
        #expect(Carousel.cardOpacity(isCentered: true, reduceMotion: false) == 1)
        #expect(Carousel.artworkScale(isCentered: false, reduceMotion: false) == 0.94)
        #expect(Carousel.cardOpacity(isCentered: false, reduceMotion: false) == 0.82)
        #expect(Carousel.artworkScale(isCentered: false, reduceMotion: true) == 1)
    }
}

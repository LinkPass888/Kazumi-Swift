import SwiftUI
import Testing
import UIKit
@testable import Runner

@MainActor
struct PopularHeroCarouselTests {
    private typealias C = PopularHeroCarousel

    @Test("各图完整等比，18pt 间距与两个邻图的四分之一只扣一次")
    func imageGeometry() {
        let sizes = [CGSize(width: 90, height: 160), CGSize(width: 160, height: 90)]
        for viewport: CGFloat in [242, 320, 358, 390, 568, 744] {
            for height: CGFloat in [160, 240, 380] {
                let w = C.cardWidth(in: viewport, imageSizes: sizes.map { Optional($0) }, availableHeight: height)
                let window = C.aperture(in: viewport, cardWidth: w)
                #expect(window <= viewport + 0.001)
                #expect(abs(window / 2 - w / 2 - 18 - w / 4) < 0.001)
                for size in sizes {
                    let h = C.artworkHeight(imageSize: size, width: w, availableHeight: height)
                    #expect(abs(w * size.height - h * size.width) < 0.001)
                    #expect(h <= height)
                }
                for page in 0..<7 {
                    let stride = w + 18
                    #expect(C.settledIndex(offsetFromStart: CGFloat(page) * stride, cardWidth: w, count: 7) == page)
                }
            }
        }
        #expect(C.cardWidth(in: 20, imageSizes: [], availableHeight: 100) == 0)
        #expect(C.settledIndex(offsetFromStart: .infinity, cardWidth: 100, count: 5) == nil)
    }

    @Test("实拍图的亮度随拖动连续变化；减弱动态只移除滚动亮度变化")
    func brightnessTracksProgress() {
        let w: CGFloat = 160
        for i in 0...100 {
            let t = Double(i) / 100
            for sign: CGFloat in [-1, 1] {
                let x = sign * CGFloat(t) * (w + 18)
                #expect(abs(C.pageOpacity(distance: x, cardWidth: w, reduceMotion: false) - (1 - 0.35 * t)) < 1e-8)
                #expect(C.pageOpacity(distance: x, cardWidth: w, reduceMotion: true) == 1)
            }
        }
    }

    @Test("实际视口与遮罩的中线像素：只有三段海报，18pt 留空，渐隐包含在邻图 1/4 内", arguments: [false, true])
    func compositePixels(reduceMotion: Bool) throws {
        let original = CGSize(width: 90, height: 160)
        let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = true
        let photo = UIGraphicsImageRenderer(size: original, format: format).image { context in
            context.cgContext.setFillColor(UIColor.white.cgColor)
            context.fill(CGRect(origin: .zero, size: original))
        }
        for size in [CGSize(width: 320, height: 240), CGSize(width: 744, height: 160)] {
            let w = C.cardWidth(in: size.width, imageSizes: [original], availableHeight: size.height)
            let a = C.aperture(in: size.width, cardWidth: w)
            let h = C.artworkHeight(imageSize: original, width: w, availableHeight: size.height)
            let art = PopularHeroArtwork(image: photo, size: size)
            let strip = HStack(spacing: C.imageGap) {
                ForEach(0..<9, id: \.self) { _ in
                    PopularHeroArtworkCard(artwork: art, width: w, height: h, viewportWidth: a, reduceMotion: reduceMotion)
                }
            }
            .fixedSize()
            .modifier(PopularHeroWindow(width: a, height: size.height, cardWidth: w))
            .frame(width: size.width, height: size.height)
            .background(.black)
            let renderer = ImageRenderer(content: strip); renderer.scale = 4
            let image = try #require(renderer.cgImage)
            let row = try #require(image.cropping(to: CGRect(x: 0, y: image.height / 2, width: image.width, height: 1)))
            var bytes = [UInt8](repeating: 0, count: image.width * 4)
            try bytes.withUnsafeMutableBytes { b in
                let ctx = try #require(CGContext(data: b.baseAddress, width: row.width, height: 1, bitsPerComponent: 8, bytesPerRow: row.width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue))
                ctx.draw(row, in: CGRect(x: 0, y: 0, width: row.width, height: 1))
            }
            var runs: [Range<Int>] = []
            var start: Int?
            for x in 0...row.width {
                let visible = x < row.width && bytes[4 * x] > 2
                if visible, start == nil { start = x }
                if !visible, let s = start { runs.append(s..<x); start = nil }
            }
            try #require(runs.count == 3) // 不能把更远的图或槽位底色误算为邻图。
            let (left, center, right) = (runs[0], runs[1], runs[2])
            let scale: CGFloat = 4
            #expect(abs(CGFloat(center.count) / scale - w) <= 1)
            for side in [left, right] { #expect(abs(CGFloat(side.count) / scale - w / 4) <= 1) }
            #expect(abs(CGFloat(center.lowerBound - left.upperBound) / scale - 18) <= 1)
            #expect(abs(CGFloat(right.lowerBound - center.upperBound) / scale - 18) <= 1)
            #expect(bytes[(center.lowerBound + center.count / 2) * 4] >= 250)
            func brightness(_ r: Range<Int>, _ fraction: CGFloat) -> UInt8 {
                bytes[(r.lowerBound + Int(CGFloat(r.count - 1) * fraction)) * 4]
            }
            #expect(brightness(left, 0.1) < brightness(left, 0.5) && brightness(left, 0.5) < brightness(left, 0.9))
            #expect(brightness(right, 0.1) > brightness(right, 0.5) && brightness(right, 0.5) > brightness(right, 0.9))
        }
    }

    @Test("两个克隆缓冲保证首尾两侧番剧相同", arguments: [2, 3, 4, 5])
    func loop(count: Int) throws {
        let ids = Array(1...count), pages = C.pages(for: ids)
        #expect(C.pages(for: []).isEmpty)
        #expect(C.pages(for: [42]).map(\.id) == [.original(42)])
        #expect(Set(pages.map(\.id)).count == pages.count)
        #expect(pages.map { ids[$0.posterIndex] } == pages.map(\.id.posterID))
        for id in [C.PageID.leadingClone(count), C.PageID.trailingClone(1)] {
            let i = try #require(pages.firstIndex { $0.id == id })
            let j = try #require(pages.firstIndex { $0.id == .original(id.posterID) })
            #expect(pages[i-1...i+1].map(\.id.posterID) == pages[j-1...j+1].map(\.id.posterID))
        }
    }
}

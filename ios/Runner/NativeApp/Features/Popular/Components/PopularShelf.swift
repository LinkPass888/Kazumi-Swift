import SwiftUI

struct PopularShelf: View {
    let row: PopularRow
    let tileWidth: CGFloat
    var zoomNamespace: Namespace.ID?
    /// 同一命名空间内，重复条目只在第一处货架登记缩放源。
    var suppressedZoomIDs: Set<Int> = []
    var onMore: (PopularListSource) -> Void

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            header

            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(row.items) { poster in
                        PopularPosterTile(
                            poster: poster,
                            tileWidth: tileWidth,
                            zoomNamespace: suppressedZoomIDs.contains(poster.id) ? nil : zoomNamespace
                        )
                    }
                }
                .scrollTargetLayout()
                .padding(.horizontal, 16)
            }
            .scrollIndicators(.hidden)
            .scrollTargetBehavior(.viewAligned)
            .clipped()
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text(row.title)
                .font(.title3.weight(.semibold))
                .foregroundStyle(PopularColors.primary(for: colorScheme))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)

            Spacer(minLength: 0)

            if let list = row.list {
                Button {
                    onMore(list)
                } label: {
                    Text("更多")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(KazumiPalette.accent(for: colorScheme))
                        .fixedSize()
                        .frame(minWidth: 44, minHeight: 44, alignment: .trailing)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("更多\(row.title)")
            }
        }
        .frame(minHeight: 44)
        .padding(.horizontal, 16)
    }
}

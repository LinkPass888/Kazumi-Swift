import SwiftUI

/// 推荐卡的独立播放入口，与封面的详情按钮分开。
struct PopularHeroPlayButton: View {
    let poster: PopularPoster
    var expanded = false

    @Environment(AppRouter.self) private var router: AppRouter?
    @Environment(LibraryStore.self) private var library: LibraryStore?
    @Environment(AppEnvironment.self) private var environment: AppEnvironment?
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let title: LocalizedStringKey = library?.record(for: poster.id) == nil ? "开始观看" : "继续观看"
        Self.styledButton(title: title, expanded: expanded, colorScheme: colorScheme, action: play)
            .accessibilityLabel(Text(title))
            .accessibilityValue(poster.displayName.isEmpty ? Text("未知番剧") : Text(verbatim: poster.displayName))
            // 独立布局宿主无需构造真实 AppEnvironment 或 LibraryStore。
            .disabled(router == nil || library == nil || environment == nil || poster.id <= 0)
    }

    /// 外观可以独立渲染，不需要加载播放或用户存储依赖。
    static func styledButton(
        title: LocalizedStringKey,
        expanded: Bool,
        colorScheme: ColorScheme,
        action: @escaping @MainActor () -> Void
    ) -> some View {
        Button(action: action) {
            Label(title, systemImage: "play.fill")
                .font(.subheadline.weight(.semibold))
                // 深色必须为纯黑；全局 onAccent 的深色档是主题色的深色调。
                .foregroundStyle(colorScheme == .dark ? Color.black : KazumiPalette.onAccent(for: colorScheme))
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 22)
                .padding(.vertical, 10)
                .frame(maxWidth: expanded ? .infinity : nil, minHeight: 40)
                .background(Capsule().fill(KazumiPalette.accent(for: colorScheme)))
                // 触控区比可见胶囊高，不把背景一起撑大。
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func play() {
        guard let router, let library, let environment else { return }
        PopularHeroPlayback.push(
            poster, history: library.history, router: router,
            isRuleInstalled: { environment.plugins.isInstalled($0) },
            hasLocalEpisode: { record in
                environment.downloads.localURL(
                    bangumiID: record.bangumiID,
                    pluginName: record.sourceRuleName,
                    number: record.episodeNumber
                ) != nil
            }
        )
    }
}

@MainActor
enum PopularHeroPlayback {
    static func push(
        _ poster: PopularPoster,
        history: [WatchRecord],
        router: AppRouter,
        isRuleInstalled: (String) -> Bool,
        hasLocalEpisode: (WatchRecord) -> Bool = { _ in false }
    ) {
        // 只从推荐根页进入；第一下同步填入路径，过渡期间第二下（即使已换卡）也不叠页。
        guard poster.id > 0, router.selectedDestination == .popular,
              router.popularPath.isEmpty, router.pendingExternalLink == nil else { return }

        let record = history.lazy
            .filter {
                $0.bangumiID == poster.id && $0.episodeNumber > 0 && $0.roadIndex >= 0
                    && ($0.progressSeconds > 0 || $0.durationSeconds > 0)
                    && !$0.sourceRuleName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
            .sorted { $0.updatedAt > $1.updatedAt }
            .first { record in
                // 没有缓存地址的老记录，由播放器按原规则、原条目名重建来源。
                if isRuleInstalled(record.sourceRuleName),
                   sourceAddress(record) != nil || !record.bangumiName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    return true
                }
                return hasLocalEpisode(record)
            }

        guard let record else {
            router.push(.bangumiSources(bangumiID: poster.id))
            return
        }
        let source = sourceAddress(record).map { address in
            PlaybackSource(
                pluginName: record.sourceRuleName,
                itemName: record.bangumiName.isEmpty ? poster.displayName : record.bangumiName,
                detailURL: address,
                directMediaURL: MediaUtility.isMediaURL(address) ? address : nil
            )
        }
        router.push(.player(
            bangumiID: record.bangumiID,
            episode: record.episodeNumber,
            source: source,
            resumeRoad: record.roadIndex,
            resumeFromHistory: true,
            resumeRule: record.sourceRuleName
        ))
    }

    /// 播放器的「返回选源」从推荐卡直达播放时会退回根页，不经过详情页的重弹逻辑。
    static func reopenSourcesAfterFailedResume(from previous: [AppRoute], router: AppRouter) {
        guard router.selectedDestination == .popular, router.popularPath.isEmpty,
              router.pendingExternalLink == nil, previous.count == 1,
              case .player(let id, _, _, _, true, .some(_)) = previous[0],
              SourceSheetCoordinator.shared.consumeShouldReopenSourcesOnReturn(for: id) else { return }
        Task { @MainActor in
            guard router.selectedDestination == .popular,
                  router.popularPath.isEmpty,
                  router.pendingExternalLink == nil else { return }
            router.push(.bangumiSources(bangumiID: id))
        }
    }

    private static func sourceAddress(_ record: WatchRecord) -> String? {
        guard let address = record.detailURL,
              !address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        // API 规则的详情地址也可以是 vod_id，交给原解析流程处理。
        return address
    }
}

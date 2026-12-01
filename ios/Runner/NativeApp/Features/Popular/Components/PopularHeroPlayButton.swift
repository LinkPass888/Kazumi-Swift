import SwiftUI

/// 推荐卡的独立播放入口，与封面的详情按钮分开。
struct PopularHeroPlayButton: View {
    let poster: PopularPoster
    var expanded = false

    @Environment(AppRouter.self) private var router: AppRouter?
    @Environment(LibraryStore.self) private var library: LibraryStore?
    @Environment(AppEnvironment.self) private var environment: AppEnvironment?
    @Environment(\.colorScheme) private var colorScheme

    private var canResume: Bool {
        guard let library, let environment else { return false }
        return PopularHeroPlayback.resumableRecord(
            for: poster,
            history: library.history,
            isRuleInstalled: { environment.plugins.isInstalled($0) },
            hasLocalEpisode: { record in
                environment.downloads.localURL(
                    bangumiID: record.bangumiID,
                    pluginName: record.sourceRuleName,
                    number: record.episodeNumber
                ) != nil
            }
        ) != nil
    }

    var body: some View {
        let title: LocalizedStringKey = canResume ? "继续观看" : "开始观看"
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
            },
            openSources: {
                PopularHeroPlayback.presentSources(
                    for: poster,
                    router: router,
                    library: library,
                    plugins: environment.plugins
                )
            }
        )
    }
}

@MainActor
enum PopularHeroPlayback {
    static func resumableRecord(
        for poster: PopularPoster,
        history: [WatchRecord],
        isRuleInstalled: (String) -> Bool,
        hasLocalEpisode: (WatchRecord) -> Bool = { _ in false }
    ) -> WatchRecord? {
        history.lazy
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
    }

    static func push(
        _ poster: PopularPoster,
        history: [WatchRecord],
        router: AppRouter,
        isRuleInstalled: (String) -> Bool,
        hasLocalEpisode: (WatchRecord) -> Bool = { _ in false },
        openSources: (() -> Void)? = nil
    ) {
        // 只从推荐根页进入；第一下同步填入路径，过渡期间第二下（即使已换卡）也不叠页。
        guard poster.id > 0, router.selectedDestination == .popular,
              router.popularPath.isEmpty, router.pendingExternalLink == nil else { return }

        let record = resumableRecord(
            for: poster,
            history: history,
            isRuleInstalled: isRuleInstalled,
            hasLocalEpisode: hasLocalEpisode
        )

        guard let record else {
            if let openSources {
                openSources()
            } else {
                router.push(.bangumiSources(bangumiID: poster.id))
            }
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

    /// 原页通过根层 `SourceSheetCoordinator` 弹出选源面板（对齐 main 行为，不推入详情页）。
    static func presentSources(
        for poster: PopularPoster,
        router: AppRouter,
        library: LibraryStore,
        plugins: PluginsController
    ) {
        presentSources(
            bangumiID: poster.id,
            fallbackItem: BangumiItem(
                id: poster.id,
                name: poster.name,
                nameCn: poster.nameCn,
                summary: poster.summary,
                airDate: poster.airDate,
                images: poster.imageURL.isEmpty ? [:] : ["large": poster.imageURL],
                ratingScore: poster.rating,
                eps: poster.totalEpisodes
            ),
            router: router,
            library: library,
            plugins: plugins
        )
    }

    static func presentSources(
        bangumiID: Int,
        fallbackItem: BangumiItem? = nil,
        router: AppRouter,
        library: LibraryStore,
        plugins: PluginsController
    ) {
        guard bangumiID > 0,
              router.selectedDestination == .popular,
              router.popularPath.isEmpty,
              router.pendingExternalLink == nil else { return }

        let infoController: InfoController
        if let cached = SourceSheetCoordinator.shared.cachedController(for: bangumiID) {
            infoController = cached
        } else {
            let entry = library.entry(for: bangumiID)
            let item = BangumiSubjectCache.shared.item(for: bangumiID)
                ?? fallbackItem
                ?? BangumiItem(
                    id: bangumiID,
                    name: entry?.name ?? "",
                    nameCn: entry?.nameCn ?? ""
                )
            let created = InfoController(item: item, plugins: plugins)
            if let cachedEpisodes = BangumiSubjectCache.shared.memoryEpisodes(for: bangumiID),
               created.episodes.isEmpty {
                created.replaceEpisodes(cachedEpisodes)
            }
            SourceSheetCoordinator.shared.cacheController(created)
            infoController = created
        }

        SourceSheetCoordinator.shared.present(
            controller: infoController,
            onPlay: { pluginName, result in
                guard router.pendingExternalLink == nil,
                      SourceSheetCoordinator.shared.isPresented else { return }
                SourceSheetCoordinator.shared.cacheController(infoController)
                SourceSheetCoordinator.shared.dismiss()
                let point = library.resumePoint(for: bangumiID, pluginName: pluginName)
                router.push(
                    .player(
                        bangumiID: bangumiID,
                        episode: point?.episode ?? 1,
                        source: PlaybackSource(
                            pluginName: pluginName,
                            itemName: result.name,
                            detailURL: result.src,
                            directMediaURL: MediaUtility.isMediaURL(result.src) ? result.src : nil
                        ),
                        resumeRoad: point?.road,
                        resumeFromHistory: true,
                        resumeRule: nil
                    )
                )
            },
            onOpenRuleShop: {
                guard router.pendingExternalLink == nil,
                      SourceSheetCoordinator.shared.isPresented else { return }
                SourceSheetCoordinator.shared.dismiss()
                router.push(.pluginShop)
            }
        )
    }

    /// 播放器的「返回选源」从推荐卡直达播放时会退回根页，在当前页重新弹出选源面板。
    static func reopenSourcesAfterFailedResume(
        from previous: [AppRoute],
        router: AppRouter,
        library: LibraryStore? = nil,
        plugins: PluginsController? = nil
    ) {
        guard router.selectedDestination == .popular, router.popularPath.isEmpty,
              router.pendingExternalLink == nil, previous.count == 1,
              case .player(let id, _, _, _, _, _) = previous[0],
              SourceSheetCoordinator.shared.consumeShouldReopenSourcesOnReturn(for: id) else { return }
        if let library, let plugins {
            Task { @MainActor in
                presentSources(bangumiID: id, router: router, library: library, plugins: plugins)
            }
        } else {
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

//
//  PlayerScreen.swift
//  Kazumi
//
//  对应 lib/pages/video/video_page.dart 的原生实现：
//  * 顶部 16:9 播放区（KSPlayer 基础画面 + 弹幕层），浮着返回与标题；
//  * 播放条：播放 / 暂停、进度、弹幕开关、超分辨率、倍速；
//  * 下方是线路与分集切换，解析中显示进度与解析日志，失败时给出原因与重试。
//

import AVFoundation
import AVKit
import MediaPlayer
import SwiftUI
import UIKit

/// 视频比例（对应原版 `lib/pages/player/controller/player_aspect_ratio.dart` 的四档）。
/// 与原版一样，播放器里的选择只在本次播放内生效，不写回设置。
enum PlayerAspectRatioMode: String, CaseIterable, Identifiable {
    case automatic
    case crop
    case stretch
    case ratio4x3

    var id: String { rawValue }

    /// 与原版 `PlayerAspectRatio.label` 逐字一致。
    var label: String {
        switch self {
        case .automatic: String(localized: "自动")
        case .crop: String(localized: "裁切填充")
        case .stretch: String(localized: "拉伸填充")
        case .ratio4x3: "4:3"
        }
    }

    /// 播放区本身的宽高比：只有 4:3 会换盒子，其余沿用 16:9。
    var frameAspectRatio: CGFloat {
        self == .ratio4x3 ? 4.0 / 3.0 : 16.0 / 9.0
    }

    /// 交给 mpv 渲染层的填充方式。
    var fillMode: MPVPlayerContainer.MPVFillMode {
        switch self {
        case .automatic, .ratio4x3: .fit
        case .crop: .crop
        case .stretch: .stretch
        }
    }

    var videoAspectOverride: String {
        self == .ratio4x3 ? "4:3" : "no"
    }

    /// 交给 AVPlayerLayer 的填充方式（原版 `BoxFit` 的等价物）。
    var videoGravity: AVLayerVideoGravity {
        switch self {
        case .automatic: .resizeAspect
        case .crop: .resizeAspectFill
        case .stretch, .ratio4x3: .resize
        }
    }
}

/// 画面下面那一片的两个页：左边选集（线路 + 集数），右边这部番的吐槽。
enum PlayerDetailTab: String, CaseIterable, Identifiable {
    case episodes = "选集"
    case comments = "评论"

    var id: String { rawValue }
}

/// 「更多」面板里的三页：主列表和两个二级页（定时关闭 / 超分辨率 / 画面比例）。
/// 用 popover 自己翻页，不依赖 Menu 的嵌套菜单——那样菜单一开就没法挡自动隐藏。
/// 更多菜单里能打开的那几个页面，一次只有一张。
enum PlayerSheet: String, Identifiable {
    case danmakuSettings
    case danmakuSource
    case airPlay
    case externalPlay
    case syncPlay
    case videoInfo

    var id: String { rawValue }
}

struct PlayerScreen: View {
    var bangumiID: Int
    var episode: Int
    var source: PlaybackSource?
    /// 续播信息（见 `AppRoute.player`）：上次那条线路，以及这次是不是「接着看」。
    var resumeRoad: Int?
    var resumeFromHistory: Bool = false
    /// 历史卡片带过来的规则名：重建播放源时按这一条取，别按番剧号取「最新那份」。
    var resumeRule: String?

    @State private var controller: PlayerController?
    /// Diagnostic identity only; it does not participate in navigation or playback.
    @State private var diagnosticPlayerID = String(UUID().uuidString.prefix(8)).lowercased()
    @State private var surface = PlayerSurfaceModel()
    /// 交给播放内核的代理（LP 5331：设置里手填的那个）。nil = 不走。
    /// 不现取：得在「开关或地址端口改了 / 回前台」时才重读一次。
    @State private var proxyURL: String?
    @State private var danmakuEnabled = true
    /// 画面量出来的宽度与尺寸：底栏宽窄断点与左栏画面比例均按左栏局部几何判断。
    @State private var surfaceWidth: CGFloat = 0
    @State private var surfaceSize: CGSize = .zero
    /// 播放区所在容器的尺寸（全屏时要按它铺满，见 `boxAspectRatio`）。
    @State private var containerSize: CGSize = .zero
    /// 播放页四周的安全区内缩（全屏时画面要绕过刘海，按它算窗口尺寸）。
    @State private var containerInsets = EdgeInsets()
    /// 非全屏（系统栏与安全区可见）时按横竖方向分槽记录的安全区快照，防止全屏隐藏系统栏后安全区归零或跨方向串用。
    @State private var portraitSafeInsetsSnapshot = EdgeInsets()
    @State private var landscapeSafeInsetsSnapshot = EdgeInsets()
    /// 整个窗口的尺寸（含安全区）。
    @State private var windowSize: CGSize = .zero
    /// 上一次转屏请求的结果，显示在「播放信息」里（Colo 2026-10-28）：
    /// 分得清是系统没给（被拒＋原因），还是我们没请求（一直「未请求」）。
    @State private var lastOrientationResult = String(localized: "未请求")
    @State private var danmakuDraft = ""
    @FocusState private var danmakuFieldFocused: Bool
    /// 这一次的暂停是「输入弹幕」引起的：收键盘后只恢复这一种（上游 2.4.0 #2708）。
    @State private var pausedForDanmakuInput = false
    @State private var playbackRate: Float = 1.0
    @State private var isScrubbing = false
    @State private var scrubValue: Double = 0
    /// 拖动时手指在进度条上的横坐标（点），目标时间跟它走。
    @State private var scrubFingerX: CGFloat = 0
    @State private var isEditingSkipSeconds = false
    @State private var skipSecondsInput = ""
    @State private var skipSecondsError: String?

    // 本批新增：画面比例、控制栏自动隐藏、锁定、长按临时倍速。
    @State private var aspectRatioMode: PlayerAspectRatioMode = .automatic
    @State private var controlsVisible = true
    /// 播放器画面区在窗口坐标系（`.global`）下的矩形，供非全屏原生侧滑返回避让。
    @State private var playerAreaWindowFrame: CGRect = .zero
    /// 上一次看到的「别的 App 占着音频会话吗」。只在变了的时候写一行日志（LP 4976）。
    @State private var lastOtherAudioPlaying: Bool?
    /// 这一集是「因为切到后台才停下的」吗——只有这种暂停才在回前台时自动接上，
    /// 用户自己按的暂停不算（LP 2026-10-29「回到前台自动播放」）。
    @State private var pausedByBackground = false
    /// 后台自动画中画。设置关着时一直是 nil：不建图层、不建控制器、不碰软件渲染。
    @State private var pictureInPicture: PictureInPictureController?
    /// 「更多」/ 倍速面板：自己握开关，好让控制层知道菜单还开着。
    ///
    /// 系统菜单不把开合告诉代码，所以另挂了一个 `SystemMenuProbe` 看它在不在，
    /// 下面的 `.task` 靠它把「菜单已经收了」这件事认出来。
    /// 每次交互 +1，body 上的 `.task(id:)` 据此取消上一轮自动隐藏并重新计时。
    @State private var hideGeneration = 0
    /// 「更多」菜单开着：开着的时候不自动收控制栏，否则菜单会变成一张点不动的死图。
    @State private var menuOpen = false
    @State private var menuOpenedAt = Date()
    @State private var probeSawMenu = false
    @State private var probeLastSeen = Date()
    /// 画面锁（LP 2026-10-28 第 4 条）：锁上手势全不响应，只留「点一下把
    /// 左边缘那颗锁定钮叫出来」。锁定钮在画面左边缘、截图钮在右边缘，
    /// 跟快退 / 快进那两颗同一行（竖向居中）。
    @State private var isSurfaceLocked = false
    /// 锁着时点一下只把解锁那一颗浮出来几秒——这是唯一的解锁入口。
    @State private var unlockAffordanceShown = false
    @State private var unlockAffordanceTask: Task<Void, Never>?
    /// 截图那一下的取景框动画进度（0 → 1 走一遍）。
    @State private var screenshotFlash: CGFloat = 0
    @State private var screenshotFlashTask: Task<Void, Never>?
    /// 收藏钮点下去的缩放（Colo 2026-10-28：0.15 秒的 spring 弹一下）。
    /// 切超分档位时在 1/4 那条线上提示一下（Colo 2026-10-28）。
    @State private var superResolutionHUD: String?
    @State private var superResolutionHUDTask: Task<Void, Never>?
    @State private var isTemporarySpeed = false
    @State private var rateBeforeTemporarySpeed: Float = 1.0
    /// 按住画面那一下的计时：手指一落下就开始数，到点就倍速。
    @State private var surfacePressTask: Task<Void, Never>?
    /// 转屏只留一条请求链：新请求先把旧的取消，旧的每一步先核对自己的代号
    /// 还是不是最新的（LP 2026-10-28「横屏切回竖屏后再也横不了」的正解）。
    @State private var orientationRequestTask: Task<Void, Never>?
    @State private var orientationGeneration = 0
    /// 系统拒绝转屏时的那句原话（回调在后台队列上到，见 `OrientationFailure`）。
    @State private var orientationFailure = OrientationFailure()
    /// 布局看到竖屏时先等它稳住再退全屏，别打断正在进行的转屏。
    @State private var landscapeExitTask: Task<Void, Never>?
    /// 本次按压是否已经进入长按状态（用来区分「松手时是短按还是长按结束」）。
    /// 全屏：画面占满窗口、横屏、隐藏状态栏，选集与线路区收起。
    /// 对应原版 `fillsWindow = fullscreen || (maxWidth > maxHeight)`。
    @State private var isFullscreen = false
    /// 这一轮全屏里是否真的横过屏；用来区分「刚进来还没转」和「用户转回去了」。
    @State private var sawLandscape = false
    /// 亮度 / 音量的横条浮层：左半边调亮度、右半边调音量，都自己画。
    @State private var gestureHUD: GestureHUDValue?
    /// 音量键的监听：它只当触发，画的是手势那条浮层（LP 2026-11-06）。
    /// 两个来源同时盯：会话音量（`AVAudioSession.outputVolume`）和 MPVolumeView
    /// 滑杆（媒体音量）。加载 / 缓冲 / 暂停时前者常常一整个阶段都不报变化，
    /// 只有滑杆会动，所以不能只挂会话那一个（LP 2026-11-08 第 3 条）。
    @State private var volumeObserver: NSKeyValueObservation?
    @State private var volumeSliderObserver: NSKeyValueObservation?
    /// 这一页还在盯音量吗：`onDisappear` 关掉，晚到的那几拍重试看见它就放弃，
    /// 别给已经离开的页面挂一个永远拆不掉的 KVO。
    @State private var isObservingVolume = false
    /// 上一次画出来的音量值：两个来源会重复报同一个值，按它去重，
    /// 免得一下按键把浮层重排两遍、定时器互相顶掉。
    @State private var lastShownVolume: Double = -1
    /// 横滑调进度时中间那朵「+15s」。
    @State private var seekHUD: Int?
    /// 双击中间那朵播放 / 暂停符号。
    @State private var playPauseHUD: String?
    /// 这一串拖动在调什么：进度、亮度还是音量。起手时按方向定死，中途不再改。
    @State private var dragAxis: DragAxis?
    /// 起手那一刻的亮度或音量。
    @State private var dragValueStart: Double?
    /// 横滑起手时这一集的进度，以及滑到哪儿（松手才真 seek）。
    @State private var seekDragStart: Double?
    @State private var seekDragTarget: Double?
    /// 浮层淡出的定时器，下一次滑动会把它作废重排。
    @State private var hudHideTask: Task<Void, Never>?
    /// 画面 1/4 处那句话的重排序号：同一句文案连着来两次（比如连着标两集）
    /// 要重新计时，不能沿用上一条的 2 秒（LP 2026-11-08）。
    @State private var hudToastSerial = 0
    /// 最近一次长按触发的时间：长按松手后系统仍会补一次短按，用它挡掉。
    @State private var lastLongPressAt: Date?
    /// 画面下面那片选中的页。
    @State private var detailTab: PlayerDetailTab = .episodes
    /// 这部番的吐槽（按需加载，进页面不拉）。
    @State private var comments: [BangumiCommentItem] = []
    @State private var commentTotal = 0
    @State private var isLoadingComments = false
    @State private var commentRequestGeneration = 0
    @State private var commentLoadFailed = false
    /// 评论：最新优先还是最早优先；切换时只在本地重排，不再请求。
    @State private var isCommentsAscending = false
    /// 当前看的是哪一集的评论（nil 就是整部番），切集时用。
    @State private var commentEpisode: Int?
    /// 100 集以上时，快速跳到某一块（每 100 集一块）。
    @State private var episodeGridPage = 0
    /// 下载选择态（LP 5084 / Colo 5090）：true 时面板顶行换成 取消 / 全选 / 下载 N 集，
    /// 格子点一下是勾选而不是切集。不弹窗，面板原地变。
    @State private var isChoosingDownloads = false
    /// 选择态里勾中的集数。
    @State private var downloadSelection: Set<Int> = []
    /// 更多菜单里几个「开个页面」的入口。收到一个枚举里，
    /// 一次只可能有一张：几个布尔各自为真时后弹的那张会被系统吞掉。
    @State private var activeSheet: PlayerSheet?
    /// 从「更多 → 弹幕检索」进来时先暂停；换完或取消，只要离开检索页就续播。
    @State private var resumesAfterDanmakuSearch = false
    /// 从「弹幕设置」进来时若正在播放先暂停；关掉弹幕设置后自动续播。
    @State private var resumesAfterDanmakuSettings = false
    /// 「播放信息」里点了媒体地址后的「已复制」提示，1.2 秒后自动收回。
    @State private var mediaURLCopied = false
    @State private var mediaURLCopiedTask: Task<Void, Never>?
    /// 横屏选集：从右侧滑进来的玻璃窗口（LP 3637 要的，不再是铺满整屏的面板）。
    @State private var showsEpisodesPanel = false
    /// 定时关闭：截止时刻，nil 就是没定。
    @State private var sleepTimerEnd: Date?
    @State private var sleepTimerChosenMinutes: Int?
    @State private var sleepTimerTask: Task<Void, Never>?
    /// 片头片尾弹窗：AniSkip 的时间轴 + 倒数 / 撤销 / 切集三态。
    @State private var skipPill = SkipSegmentPillModel()
    /// 桌面端与外接指针交互状态（§8）。
    @State private var hasDetectedPointer = false
    @State private var lastHoverLocation: CGPoint?
    @State private var pointerIdleHideTask: Task<Void, Never>?
    @State private var pointerCursorHidden = false
    @State private var isHoveringVolumeControl = false
    @State private var volumeHoverDismissTask: Task<Void, Never>?
    /// 播放页内呼出选源面板的控制器与「去规则仓库」延迟跳转标志（§6）。
    @State private var playerSourceController: InfoController?
    @State private var openRuleShopAfterSourceSheet = false
    /// 宽屏非全屏左栏下方信息卡使用的番剧元数据缓存。
    @State private var bangumiInfo: BangumiItem?

    @Environment(AppEnvironment.self) private var environment
    @Environment(SettingsStore.self) private var settings
    /// 主题色分深浅两档，菜单跟着走（Colo 3344）。
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dismiss) private var dismiss
    /// 由现有 UIScene 通知维护的播放策略标志；诊断另外读取实际 activationState。
    @State private var sceneIsActive = true

    /// 常规宽度（iPad、Duo 内屏）：全屏就地铺开，不转屏、不强制横屏
    /// （Colo 7725 §4.2 A）。compact（手机、外屏）保持原来的横屏全屏。
    private var usesInlineFullscreen: Bool { horizontalSizeClass == .regular }

    /// 宽形态非全屏下右侧「选集 / 评论」面板自适应宽度（336–420pt，随总宽弹性缩放）。
    private static func wideSidebarWidth(for totalWidth: CGFloat) -> CGFloat {
        min(max((totalWidth * 0.39).rounded(), 336), 420)
    }

    /// 宽形态非全屏左栏下方信息区保留的最小高度，确保标题与操作胶囊始终完整可见。
    private static let minWideInfoHeight: CGFloat = 148

    /// 非全屏且宽形态（`width > height`）改左右两栏：
    /// 左栏为「顶部 16:9 画面 ＋ 下方番剧信息与换源/追番/下载操作区」，右栏专职「选集 / 评论」。
    private var isWideSplitLayout: Bool {
        !isFullscreen && containerSize.width > containerSize.height && containerSize.width > 0
    }

    /// 画面与控制层的安全区忽略范围：非全屏一律保留系统安全区（返回 `[]`），
    /// 全屏态统一忽略四边容器安全区并交由 `controlLeadingPadding` / `fullscreenBottomPadding` 精确控制边距，
    /// 避免自定义 `PlayerStageLayout` 在手机横屏全屏下被外层 `NavigationStack` 残留顶部安全区整体下推。
    private var videoIgnoredSafeAreaEdges: Edge.Set {
        isFullscreen ? .all : []
    }

    /// 同一棵扁平视图树承载上下单栈、宽形态左右主副工作台与全屏态切换：
    /// `playerArea` 恒为第 0 个子视图，折叠屏开合、旋转与全屏切换全程零重建、不断流。
    private func adaptivePlayerLayout(_ controller: PlayerController) -> some View {
        PlayerStageLayout(
            isFullscreen: isFullscreen,
            isWideSplit: isWideSplitLayout,
            videoAspectRatio: max(aspectRatioMode.frameAspectRatio, 0.1)
        ) {
            playerArea(controller)
                .layoutValue(key: PlayerStageRoleKey.self, value: .player)
            if !isFullscreen, isWideSplitLayout {
                widePlayerInfoCard(controller)
                    .layoutValue(key: PlayerStageRoleKey.self, value: .wideInfo)
            }
            if !isFullscreen {
                episodeArea(controller)
                    .layoutValue(key: PlayerStageRoleKey.self, value: .episodes)
            }
        }
    }

    /// 非全屏（状态栏与侧栏可见）时按宽高方向分槽更新安全区快照，避免旋转、折叠或全屏隐藏系统层后丢失边距。
    private func recordSafeAreaGeometry(size: CGSize, insets: EdgeInsets) {
        containerSize = size
        containerInsets = insets
        guard !isFullscreen, size.width > 0, size.height > 0 else { return }
        if size.width > size.height {
            landscapeSafeInsetsSnapshot = insets
        } else {
            portraitSafeInsetsSnapshot = insets
        }
    }

    /// 画面那一半（body 的前半截）。
    ///
    /// 从 body 里拆出来的：整条修饰符链太长，编译器的类型检查会超时
    /// （`unable to type-check this expression in reasonable time`）。
    private var playbackScaffold: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            Group {
                if let controller {
                    adaptivePlayerLayout(controller)
                        .ignoresSafeArea(.container, edges: ignoresWindowEdges ? .all : [])
                } else {
                    ProgressView()
                        .tint(.white)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }

                // 全屏右侧滑入的选集抽屉（§7 G3）：上下及右侧各留 16pt 边距、四角 28pt 连续圆角玻璃悬浮面板。
                if showsEpisodesPanel, let controller {
                    Color.black.opacity(0.28)
                        .ignoresSafeArea()
                        .transition(.opacity)
                        .onTapGesture { closeEpisodesPanel() }

                    HStack(spacing: 0) {
                        Spacer(minLength: 0)
                        episodesPanel(controller)
                    }
                    .ignoresSafeArea(.container, edges: .all)
                    .transition(.move(edge: .trailing))
                }
            }
        }
        .animation(.easeOut(duration: 0.12), value: showsEpisodesPanel)
        .background(Color.black.ignoresSafeArea())
        // 竖屏全屏不做：先真的横过屏，之后用户又转回竖屏，才退出全屏。
        // 只看「现在是不是竖的」会误判——刚点全屏、屏幕还没来得及转的那一帧
        // 本来就是竖的，那样一进就被自己的判据弹出来（LP 2026-10-25 现场）。
        .background {
            GeometryReader { proxy in
                Color.clear
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { windowSize = $0 }
            }
            .ignoresSafeArea()
        }
        .background {
            GeometryReader { proxy in
                Color.clear
                    .onAppear {
                        logLifecycleSnapshot("onAppear")
                        SourceSheetCoordinator.shared.shouldReopenSourcesOnReturn = false
                        recordSafeAreaGeometry(size: proxy.size, insets: proxy.safeAreaInsets)
                        updateIdleTimer()
                    }
                    .onChange(of: proxy.safeAreaInsets) { _, insets in
                        recordSafeAreaGeometry(size: proxy.size, insets: insets)
                    }
                    .onChange(of: proxy.size) { _, size in
                        recordSafeAreaGeometry(size: size, insets: proxy.safeAreaInsets)
                        // 常规宽度不按宽高猜方向：不转屏，也就没有「横过以后又转回去」
                        // 这回事（Colo 7725 §4.2 A）。
                        if !usesInlineFullscreen, size.width > size.height {
                            sawLandscape = true
                            landscapeExitTask?.cancel()
                            landscapeExitTask = nil
                            surface.requestRender()
                        } else if !usesInlineFullscreen, isFullscreen, sawLandscape {
                            sawLandscape = false
                            // 等竖屏稳住再退：转屏途中会报几帧中间尺寸，见一帧竖的
                            // 就退全屏会把正在进行的转屏打断（@developer3 4308 的第四条）。
                            landscapeExitTask?.cancel()
                            landscapeExitTask = Task { @MainActor in
                                try? await Task.sleep(for: .milliseconds(400))
                                guard !Task.isCancelled, isFullscreen, sawLandscape == false,
                                      containerSize.width <= containerSize.height
                                else { return }
                                exitFullscreen()
                            }
                        }
                    }
            }
        }
        .statusBarHidden(isFullscreen)
        // 全屏连 home 指示条一起藏：LP 2026-10-29 定这里保持原样（不动这一行）。
        // 「上滑退 app 要两下」改在手势那侧：画面最底下那条起手让给系统。
        .persistentSystemOverlays(isFullscreen ? .hidden : .automatic)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .navigationBar)
        .toolbar(.hidden, for: .tabBar)
        .background {
            KazumiSwipeBackEnabler(
                isEnabled: !isFullscreen
                    && !showsEpisodesPanel
                    && activeSheet == nil
                    && !isEditingSkipSeconds
                    && !SourceSheetCoordinator.shared.isPresented,
                excludedWindowRect: playerAreaWindowFrame
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .ignoresSafeArea()
        }
        // 播放器页面范围内把 tint 压回系统黑白：AppRoot 那句全局 .tint(accentColor)
        // 会顺着 tint 环境传到菜单行上，菜单的符号就变主题色
        // （LP 2026-10-28；Colo 4282 / @developer3）。选集、评论那几颗菜单
        // 在行上显式写了自己那份主题色，不受这句影响。
        .tint(.primary)
        .overlay(alignment: .top) { toastView }
        .overlay { skipSecondsDialog }
        .sheet(item: $activeSheet, onDismiss: {
            scheduleControlsHide()
            if resumesAfterDanmakuSearch {
                resumesAfterDanmakuSearch = false
                surface.play()
            }
            if resumesAfterDanmakuSettings {
                resumesAfterDanmakuSettings = false
                surface.play()
            }
        }) { sheet in
            sheetContent(sheet)
        }
    }

    var body: some View {
        desktopInputObservers
    }

    /// 第四段修饰符：硬件键盘快捷键（`.onKeyPress`）与选源面板后续跳转（§6 / §8）。
    private var desktopInputObservers: some View {
        screenLifecycleObservers
            .focusable(!danmakuFieldFocused && !isEditingSkipSeconds && activeSheet == nil)
            .focusEffectDisabled()
            .onKeyPress(phases: .down) { press in
                handlePlayerKeyPress(press)
            }
            .onChange(of: SourceSheetCoordinator.shared.isPresented) { _, presented in
                if !presented, openRuleShopAfterSourceSheet {
                    openRuleShopAfterSourceSheet = false
                    environment.router.push(.pluginShop)
                }
            }
    }

    /// 第一段修饰符：提示气泡、全屏、播放状态、进度条。
    ///
    /// 这一串拆成几段，是因为整条链放在一个表达式里，编译器的类型检查会超时
    /// （「unable to type-check this expression in reasonable time」）。
    private var contentObservers: some View {
        playbackScaffold
        // 竖屏侧滑返回：导航栏藏了之后系统的手势会失效，这里把它接回来（全屏时不认）。

        .animation(.easeOut(duration: 0.2), value: surface.toastMessage)
        .animation(.easeOut(duration: 0.2), value: surface.hudToastMessage)
        // 弹幕拉不到的时候说一句原因（Ato：对不上号 / 接口失败要说，
        // 「这集本来就没弹幕」是正常情况，安静地不显示）。
        // 「看到 90% 自动标为看过」成了也说一句，跟倍速/收藏同一处（1/4 那条线）。
        //
        // 文案永远是同一句「已标记本集看过」：以前服务端只存这句字符串，连标两集
        // 值没变，`onChange` 就不再触发——只有第一集有提示，后面全没有，
        // 而 Bangumi 上其实每集都标上了（LP 2026-11-08）。服务端现在带序号，
        // 这里再抬一次 `hudToastSerial`，让同一句也能把 2 秒重新计时。
        .onChange(of: environment.bangumiProgress.markedNotice) { _, notice in
            guard let notice else { return }
            hudToastSerial &+= 1
            surface.hudToastMessage = notice.message
            environment.bangumiProgress.clearMarkedNotice()
        }
        .onChange(of: environment.bangumiProgress.failureNotice) { _, notice in
            guard let notice else { return }
            hudToastSerial &+= 1
            surface.hudToastMessage = notice.message
            environment.bangumiProgress.clearFailureNotice()
        }
        // 下载失败说一句带原因的（LP 5115）：格子上不再挂红点，改成弹一下。
        .onChange(of: environment.downloads.failureNotice) { _, message in
            guard let message, !message.isEmpty else { return }
            surface.hudToastMessage = message
            environment.downloads.failureNotice = nil
        }
        // 进页面 / 切线路把剧集列表重新拉一遍时，上一轮的失败痕迹一并清掉，
        // 格子回到「没下过」（LP 5115）。
        .onChange(of: controller?.currentEpisode) { _, _ in
            playPauseHUD = nil
            if let controller {
                environment.downloads.clearFailures(recordKey: downloadRecordKey(controller))
            }
        }
        .onChange(of: controller?.danmakuMessage) { _, message in
            if let message, !message.isEmpty {
                // 放画面 1/4 那条线上（LP 4773），跟倍速/收藏/定时关闭同一个位置。
                surface.hudToastMessage = message
            }
        }
        .onChange(of: SyncplayManager.shared.lastToast) { _, toast in
            if let toast, !toast.isEmpty {
                surface.hudToastMessage = toast
            }
        }
        .onChange(of: activeSheet) { _, sheet in
            if sheet == .danmakuSettings {
                if surface.isPlaying {
                    resumesAfterDanmakuSettings = true
                    surface.pause()
                }
            }
        }
        .onChange(of: controller?.danmakuStatus) { _, status in
            switch status {
            case .unavailable, .failed:
                danmakuEnabled = false
            case .idle, .loading, .ready, .empty, nil:
                break
            }
        }
        // 退出全屏时把选集窗口收掉：它只属于横屏，留着会压在竖屏的选集区上。
        .onChange(of: isFullscreen) { _, fullscreen in
            if !fullscreen, showsEpisodesPanel {
                closeEpisodesPanel()
            }
            surface.requestRender()
        }
        .onChange(of: controller?.phase) { _, phase in
            if phase == .ready {
                scheduleControlsHide()
                SourceSheetCoordinator.shared.clearFailedReturnToSources()
            } else if case .failed = phase {
                SourceSheetCoordinator.shared.markFailedReturnToSources(bangumiID: bangumiID)
            }
        }
        .onChange(of: surface.errorMessage) { _, error in
            if error != nil {
                SourceSheetCoordinator.shared.markFailedReturnToSources(bangumiID: bangumiID)
            }
        }
        .onChange(of: surface.isPlaying) { _, playing in
            // 无论播放还是暂停均跟随全局倒计时隐藏控制栏；状态切换时若控制栏可见则重算倒计时。
            updateIdleTimer()
            if controlsVisible {
                scheduleControlsHide()
            }
            pictureInPicture?.setPlaying(playing)
            // 用户亲手按的暂停不归「回前台自动播放」管。
            if playing {
                // 切后台那一拍我们刚 pause()，内核还会有一两个快照报「还在走」，
                // 那不是用户的意思：只有在前台真的播起来，才算「用户亲手按的暂停」
                // 作废。不然这一拍会把 pausedByBackground 洗掉，回前台就不续播了。
                if isForegroundActive { pausedByBackground = false }
                // 起播那一刻立即写一次：不然要等到下一个 2 秒节拍，
                // 万一这期间出事，控制中心一次都没写出去过。
                syncNowPlaying()
            }
        }
        .onChange(of: isScrubbing) { _, scrubbing in
            if scrubbing {
                showControls()
            } else {
                scheduleControlsHide()
            }
        }
    }

    /// 第二段修饰符：250ms 节拍、切前后台、画中画设置、快进秒数输入。
    private var playbackObservers: some View {
        contentObservers
        // 片头片尾弹窗：跟播放内核同一个 250ms 节拍（快照泵就是这条节拍），
        // 位置 / 时长喂进去、seek 和切集请求接出来。时间轴只查一次，
        // 用户把 AniSkip 关了就把手上这份清掉。
        .task {
            // 控制中心那几颗键只接一次：接在画面上，它们才真能暂停、切集、拖进度。
            configureNowPlayingCommands()
            // 一进页面就把代理读一次：开关本来就开着的那次播放不靠别的时机。
            refreshProxy()
            // 节拍计数只活在这个循环里：写进 @State 会让整个播放页每 250ms
            // 重新求值一次，白白增加 SwiftUI 的 body 开销。
            var nowPlayingTick = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled else { return }
                if let controller {
                    controller.maybeLoadSkipSegments(
                        duration: surface.duration,
                        enabled: settings.aniSkipLookup
                    )
                    skipPill.segments = settings.aniSkipLookup ? controller.skipSegments : .empty
                    skipPill.hasNextEpisode = controller.currentEpisode < controller.episodes.count
                }
                skipPill.isPlaybackReady = surface.hasStartedPlayback
                skipPill.position = surface.currentTime
                skipPill.duration = surface.duration
                skipPill.isScrubbing = isScrubbing
                skipPill.update()
                // 「正在播放」每 2 秒同步一次进度：只在状态变化时写的话，
                // 拖动进度、跨集以后控制中心那条进度会停在旧位置。
                nowPlayingTick += 1
                if nowPlayingTick % 8 == 0 {
                    syncNowPlaying()
                }
                if nowPlayingTick % 4 == 0 {
                    updateIdleTimer()
                }
                if let target = skipPill.consumeSeekTarget() {
                    surface.seek(to: target)
                }
                if skipPill.consumeNextEpisodeRequest() {
                    nextEpisode()
                }
            }
        }
        // 后台播放关着就退到后台即暂停；开着则让音频会话保持可播，
        // 熄屏 / 切出去继续出声（LP 清单「后台播放」，默认关）。
        // 具体做什么拆到下面两个方法里：这个闭包自己已经很长，再往里塞
        // 编译器的类型检查会超时（「unable to type-check in reasonable time」）。
        // 保留现有 UIScene 通知订阅和处理顺序。
        // 回调标记仅表示收到通知，不表明其触发来源。
        .onReceive(NotificationCenter.default.publisher(for: UIScene.didEnterBackgroundNotification)) { notification in
            guard sceneMatchesPlayer(notification.object as? UIScene) else { return }
            sceneIsActive = false
            logLifecycleSnapshot("UIScene.didEnterBackgroundNotification.received", scene: notification.object as? UIScene)
            // 进后台 / 锁屏一律放弃常亮；回前台且还在播再重新判断。
            updateIdleTimer()
            // 记录通知回调时的音频会话和卡片字段，不据此推断卡片点击结果。
            PlayerAudioSession.shared.logSnapshot(String(localized: "切到后台"))
            handleBackground()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIScene.didActivateNotification)) { notification in
            guard sceneMatchesPlayer(notification.object as? UIScene) else { return }
            sceneIsActive = true
            logLifecycleSnapshot("UIScene.didActivateNotification.received", scene: notification.object as? UIScene)
            updateIdleTimer()
            handleForeground()
            // 回前台重新读一次代理：用户可能刚把代理工具打开/关掉。
            refreshProxy()
        }
        // 手填的代理改了也要重读：开关或地址任何一个变了都算。
        .onChange(of: settings.proxyEnabled) { _, _ in
            refreshProxy()
        }
        .onChange(of: settings.proxyUrl) { _, _ in
            refreshProxy()
        }
        .onChange(of: settings.backgroundAutoPiP) { _, enabled in
            if enabled {
                makePictureInPictureController(settingsStore: settings)
            } else {
                pictureInPicture?.setAutomaticStartAllowed(false)
            }
        }
        .onChange(of: isEditingSkipSeconds) { _, editing in
            if editing {
                showControls()
            } else {
                scheduleControlsHide()
            }
        }
    }

    /// 第三段修饰符：控制栏自动隐藏、启动、定期落进度、离开页面。
    private var screenLifecycleObservers: some View {
        playbackObservers
        // 自动隐藏：用 `.task(id:)` 而不是自建 Task，离开页面时系统会自己取消。
        .task(id: menuOpen) {
            guard menuOpen else { return }
            // 看菜单还在不在：在就不收控制栏，收了就恢复自动隐藏。
            while !Task.isCancelled && menuOpen {
                try? await Task.sleep(for: .milliseconds(300))
                if SystemMenuProbe.isPresented {
                    probeSawMenu = true
                    probeLastSeen = Date()
                } else if probeSawMenu, Date().timeIntervalSince(probeLastSeen) > 1.2 {
                    // 菜单已经收了：控制栏恢复自动隐藏。
                    menuOpen = false
                    probeSawMenu = false
                    scheduleControlsHide()
                } else if !probeSawMenu, Date().timeIntervalSince(menuOpenedAt) > 45 {
                    // 探测器没认出来（换过实现就不一定认得出），留个上限，别把控制栏钉死。
                    menuOpen = false
                    scheduleControlsHide()
                }
            }
        }
        .task(id: hideGeneration) {
            guard canHideControls else { return }
            let seconds = Double(settings.playerControllerLayerDisappearTime) / 1000
            var remaining = seconds
            var sawMenu = false
            while true {
                try? await Task.sleep(for: .seconds(remaining))
                guard !Task.isCancelled, canHideControls else { return }
                // 系统菜单（`Menu`）开着就停在原地：它不报开合，只能看它在不在。
                if SystemMenuProbe.isPresented {
                    sawMenu = true
                    remaining = 0.4
                    continue
                }
                if sawMenu {
                    // 菜单刚关掉：重新按设置全额起算，不是接着漏下的时间收。
                    sawMenu = false
                    remaining = seconds
                    continue
                }
                withAnimation(.easeOut(duration: 0.2)) {
                    controlsVisible = false
                }
                return
            }
        }
        .task {
            await bootstrapPlaybackIfNeeded()
        }
        .task(id: bangumiID) {
            if let cached = BangumiSubjectCache.shared.item(for: bangumiID) {
                bangumiInfo = cached
            } else if bangumiID > 0 {
                bangumiInfo = await BangumiAPI.info(id: bangumiID)
            }
        }
        // 音量键监听跟画面有没有起播无关（LP 2026-11-08 第 3 条）：只要人还在播放页，
        // 按音量键就该出那条横条。单独一条 task 装，不挂在起播流程里——
        // 那条流程在解析阶段就返回了，晚装的监听要等下一集才有。
        .task {
            observeSystemVolume()
        }
        // 音量键到 0（再按减）/ 100（再按加）那两下系统不给任何信号：
        // 值没变，`AVAudioSession.outputVolume` 与 MPVolumeView 滑杆都不报，
        // 私有那条 `AVSystemController_...` 通知在本机也不发。公开 API 没有
        // 「按了但没变」的钩子，这条就此作罢（LP 2026-11-08：做不到就不做）。
        .task {
            // 播放期间定期落一次进度；退出与播完时还会各写一次。
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(12))
                guard !Task.isCancelled else { return }
                guard let controller else { continue }
                persistProgress(controller)
            }
        }
        .onDisappear {
            if isPlaybackFailed {
                SourceSheetCoordinator.shared.markFailedReturnToSources(bangumiID: bangumiID)
            }
            // A view lifecycle callback is not evidence of a deliberate return action.
            logLifecycleSnapshot("onDisappear.beforeCardClear")
            // 保留现有清理顺序。
            NowPlayingCenter.shared.clear()
            restoreAudioSessionAfterPlayer()
            volumeObserver?.invalidate()
            volumeObserver = nil
            volumeSliderObserver?.invalidate()
            volumeSliderObserver = nil
            isObservingVolume = false
            pointerIdleHideTask?.cancel()
            pointerIdleHideTask = nil
            volumeHoverDismissTask?.cancel()
            volumeHoverDismissTask = nil
            pointerCursorHidden = false
            // 离开播放器：屏幕常亮无论如何都要还回去，不能带出这个页面。
            UIApplication.shared.isIdleTimerDisabled = false
            // 先摘掉结束回调，避免关闭播放器时的 finish 又被当成「播完」触发连播。
            surface.onFinish = nil
            surface.onPlaybackStarted = nil
            surface.onPlayStateBroadcast = nil
            SyncplayManager.shared.onRemotePlay = nil
            SyncplayManager.shared.onRemotePause = nil
            SyncplayManager.shared.onRemoteSeek = nil
            SyncplayManager.shared.disconnect()
            // 长按手势若被系统取消，松手回调不会来，退出时兜一次恢复。
            endTemporarySpeed()
            // 横屏直接离开时先明确请求竖屏；只放开方向集合不会触发旋转，
            // 开着系统竖屏锁时其它页面会继续停在横屏。
            isFullscreen = false
            sawLandscape = false
            if !usesInlineFullscreen, isWindowLandscape {
                requestOrientation(.portrait, releaseAfterSuccess: true)
            } else {
                releaseOrientation()
            }
            if let controller { persistProgress(controller) }
            // 画中画先拆：它的取帧任务绑定当前 mpv 引擎，
            // 必须赶在 `surface.stop()` 之前取消。
            pictureInPicture?.teardown()
            pictureInPicture = nil
            surface.stop()
            controller?.stop()
        }
    }

    /// Read-only view state plus actual scene activation states, separate from sceneIsActive.
    private func logLifecycleSnapshot(_ event: String, scene: UIScene? = nil, details: String = "") {
        let state = "player=\(diagnosticPlayerID) controllerPresent=\(controller != nil)"
            + " sceneIsActive=\(sceneIsActive) isPlaying=\(surface.isPlaying)"
            + " corePaused=\(surface.corePaused) coreIdle=\(surface.coreIdle)"
            + " isReady=\(surface.isReady) position=\(surface.currentTime) duration=\(surface.duration)"
            + " pausedByBackground=\(pausedByBackground) fullscreen=\(isFullscreen)"
        PlaybackLifecycleDiagnostics.log("PlayerScreen.\(event)", scene: scene,
                                         details: details.isEmpty ? state : "\(state) \(details)")
    }

    /// 各种半屏页面的内容。抽成方法是因为原来这段 switch 直接写在 `.sheet` 里，
    /// 修饰符链一长，编译器的类型检查就超时了。
    @ViewBuilder
    private func sheetContent(_ sheet: PlayerSheet) -> some View {
        switch sheet {
        case .danmakuSettings:
            NavigationStack {
                DanmakuSettingsScreen()
                    .navigationTitle("弹幕设置")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        // 右上角关闭：跟下滑关闭是同一个动作。标题居中，
                        // 左边不放东西，也不再加「取消」（Colo 2026-10-27）。
                        ToolbarItem(placement: .topBarTrailing) {
                            Button {
                                dismissKeyboard()
                                activeSheet = nil
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 17, weight: .regular))
                                    // 弹窗是浅底，跟系统走；白色只属于播放器的控制层
                                    // （LP 2026-10-28「关闭怎么变白色了」/ Colo 同条）。
                                    .foregroundStyle(.primary)
                                    .frame(width: 44, height: 44)
                                    .contentShape(Rectangle())
                            }
                            .accessibilityLabel("关闭")
                        }
                    }
            }
            .environment(settings)
            .environment(environment.router)
        case .danmakuSource:
            NavigationStack {
                DanmakuSourceSheet(
                    initialKeyword: danmakuInitialKeyword,
                    currentEpisode: controller?.currentEpisode ?? episode,
                    onSelectEpisode: applyManualDanmaku
                )
            }
            .presentationDetents([.medium, .large])
        case .airPlay:
            airPlaySheet
        case .externalPlay:
            externalPlaySheet
        case .syncPlay:
            SyncPlaySheet(
                settings: settings,
                isPresented: Binding(
                    get: { activeSheet == .syncPlay },
                    set: { if !$0 { activeSheet = nil } }
                ),
                surface: surface
            )
        case .videoInfo:
            videoInfoSheet
        }
    }

    /// 进页面时把播放器建起来（原来直接写在 `.task` 闭包里）。
    ///
    /// 搬出来是因为那个闭包太大了：编译器的类型检查在那里超时（413 行）。
    /// 逻辑一行没改。
    private func bootstrapPlaybackIfNeeded() async {
        guard controller == nil else { return }
        SourceSheetCoordinator.shared.shouldReopenSourcesOnReturn = false
        // 先把两个 store 取成局部常量：闭包会长期挂在 surface 上，
        // 这样试不会把整个 View（含 @Environment 包装器）一起捕获。
        let settingsStore = settings
        let library = environment.library
        danmakuEnabled = settingsStore.danmakuEnabled
        applyAudioSessionPolicy()
        playbackRate = Float(settingsStore.playSpeed)
        // 默认视频比例：设置页选的那一档作为这次播放的起点，
        // 播放器里再改只影响这一次（与原版一样不写回设置）。
        aspectRatioMode = settingsStore.defaultAspectRatio
        let created = PlayerController(
            bangumiID: bangumiID,
            episode: episode,
            source: source,
            plugins: environment.plugins,
            library: library,
            resumeRoad: resumeRoad,
            resumeFromHistory: resumeFromHistory,
            resumeRule: resumeRule,
            // 离线播放（Colo 5174）：这集在本地有文件就直接放它。
            // 按番剧 + 规则名查，不管线路：下的时候是哪条线路、现在进的是哪条，
            // 对用户来说都是「这集我下过」。
            localFile: { number in
                return environment.downloads.localURL(
                    bangumiID: bangumiID,
                    pluginName: source?.pluginName ?? resumeRule ?? "",
                    number: number
                )
            },
            // 在线列表抓不到时退回这份下载记录：只列已下载的集。
            downloadedNumbers: {
                environment.downloads.downloadedNumbers(
                    bangumiID: bangumiID,
                    pluginName: source?.pluginName ?? resumeRule ?? ""
                )
            },
            // 本集加进了下载但还没下完：走在线解析时画面要说一句（Camo 5208）。
            episodeIncomplete: { number in
                environment.downloads.isEpisodeIncomplete(
                    bangumiID: bangumiID,
                    pluginName: source?.pluginName ?? resumeRule ?? "",
                    number: number
                )
            }
        )
        controller = created
        // 上一集 / 下一集必须在拿到 controller **之后**接：早接一步抓到的是 nil（LP 5042）。
        bindEpisodeRemoteCommands(created)
        // 默认倍速：就绪 / 重新起播时由画面模型再补一次（AVPlayer 会回到 1.0）。
        let startSpeed = Float(settingsStore.playSpeed)
        surface.setPlaybackRate(startSpeed)
        // 自动连播：正常播完后根据设置决定是否切到下一集。
        // 起播稳定后把嗅探用的 WebView 放掉（LP 4938 Step 2）：媒体地址已经解析到、
        // mpv 已经在放，那个隐藏页面就没有存在的必要了。WKWebView 只要还活着，它的
        // WebContent 子进程就还在，跟 mpv、画中画控制器一起向系统认领媒体路由——
        // 切后台那一秒三方抢路由，灵动岛 / 锁屏点击就失效。
        // 回调由 `PlayerSurfaceModel` 在「首帧之后又过了 0.15 秒」那一刻发一次
        // （见 `onPlaybackStarted`）；不写在 SwiftUI 的 `.onChange` 里，那串 modifier
        // 已经长到编译器的类型检查会超时。
        //
        // 必须挂在这里、不能挂在上面 `applyAudioSessionPolicy()` 里：那一步跑在
        // `controller = created` **之前**，闭包弱引用抓到的是当时还是 nil 的那个值，
        // 回调等于永远是空的（2026-10-30 模拟器上就是这么一次都没释放）。
        surface.onPlaybackStarted = { [weak created] in
            created?.releaseSourceWebView()
            // mpv 的 `ao_audiounit` 在音频流初始化那一刻会把会话重设一遍
            // （真机日志里 `模式=AVAudioSessionModeMoviePlayback` 就是它盖的，LP 4993）。
            // 所以起播一稳定就立刻掰回 `.default`，不等 2 秒那一次轮询。
            PlayerAudioSession.shared.reapplyIfNeeded()
            updateIdleTimer()
            if let ep = created?.currentEpisode, surface.duration > 0 {
                SyncplayManager.shared.onLocalEpisode(title: "EP\(ep)", duration: surface.duration)
            }
            if settingsStore.backgroundAutoPiP,
               pictureInPicture?.hasOngoingPictureInPicture != true,
               isForegroundActive {

[Showing lines 1-974 of 5838. (stopped before byte limit; no partial line returned) Use offset=975 to continue.]
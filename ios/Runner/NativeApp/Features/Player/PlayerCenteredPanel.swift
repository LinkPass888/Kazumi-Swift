//
//  PlayerCenteredPanel.swift
//  Kazumi
//
//  「更多」菜单弹窗的外壳：非全屏居中面板、全屏右侧抽屉。
//  SwiftUI 的 sheet 在 iPhone 上做不到居中六成宽，改用透明背景
//  fullScreenCover 里居中面板；全屏改选集抽屉样式（见文件尾）。
//  不能挂播放页 overlay：面板内容都是 NavigationStack + Form/List
//  根视图，塞进 overlay 会参与播放页布局/安全区/工具栏传播，
//  真机把播放器挤出去、面板不弹出（LP 2026-12-11）。内容本身
//  不改，只换呈现形态；关闭统一走 onClose（PlayerScreen 把
//  menu.activeSheet 置 nil，控制层计时在那边的 onChange 里
//  等价处理）。
//

import SwiftUI

/// 居中面板：宽约屏幕六成（竖屏手机六成太窄装不下表单，下限
/// 300pt；上限 640pt 免得大屏铺太开），高不超过可用区 86%，
/// 横竖屏都居中且不贴安全区。点面板外关闭，外面透明无变暗
/// 遮罩（LP 2026-12-11 定：遮罩没必要）；可用区是 cover 的
/// 安全区，键盘弹起时它随之收高，面板跟着收高居中，输入框
/// 不被遮住，面板内列表照常滚动。系统 cover 的滑动动画已在
/// PlayerScreen 关掉，面板自己淡入缩放。
struct PlayerCenteredPanel<Content: View>: View {
    /// 窗口宽（六成按它算，不按扣掉刘海安全区后的可用宽）。
    var screenWidth: CGFloat
    var onClose: () -> Void
    @ViewBuilder var content: () -> Content

    @Environment(\.colorScheme) private var colorScheme
    @State private var appeared = false

    var body: some View {
        GeometryReader { proxy in
            let panelWidth = min(
                max(screenWidth * 0.6, 300),
                min(640, max(0, proxy.size.width - 32))
            )
            let panelHeight = min(proxy.size.height * 0.86, max(0, proxy.size.height - 32))

            ZStack {
                Button {
                    onClose()
                } label: {
                    Color.clear
                        .ignoresSafeArea()
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "关闭面板"))

                content()
                    .frame(width: panelWidth, height: panelHeight)
                    .background(KazumiPalette.groupedBackground(for: colorScheme))
                    .clipShape(RoundedRectangle(cornerRadius: KazumiPalette.cardCornerRadius, style: .continuous))
                    .shadow(color: .black.opacity(0.35), radius: 24, y: 8)
                    .scaleEffect(appeared ? 1 : 0.96)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .opacity(appeared ? 1 : 0)
        }
        .onAppear {
            withAnimation(.easeOut(duration: 0.2)) {
                appeared = true
            }
        }
    }
}

/// 全屏抽屉标题行：标题居左、关闭居右，与选集抽屉顶行同一套
/// 尺寸——行高 44、左右边距 16、右侧按钮 44×44 热区
/// （LP 2026-12-11）。抽屉形态下内容自带的导航栏藏掉，
/// 滚动时不再浮出与玻璃不同色的材质底；关闭走 onClose，
/// 与黑幕点按同一条滑出路径。
struct PlayerDrawerHeader: View {
    var title: String
    var onClose: () -> Void
    /// 子页面返回（关键词屏蔽）：有值时标题左侧加返回箭头。
    var onBack: (() -> Void)? = nil

    var body: some View {
        HStack(spacing: 8) {
            if let onBack {
                Button {
                    onBack()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Color.primary)
                        .frame(width: 28, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("返回")
            }
            Text(title)
                .font(.headline)
                .foregroundStyle(Color.primary)
                .lineLimit(1)
            Spacer(minLength: 0)
            Button {
                onClose()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 17, weight: .regular))
                    .foregroundStyle(Color.primary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭")
        }
        .padding(.horizontal, 16)
        .frame(height: 44)
    }
}

/// 全屏弹窗外壳：改成选集抽屉那种右侧悬浮面板（LP 2026-12-11）。
/// 位置、宽度、圆角、阴影、边距与进出方式照 `PlayerEpisodesDrawer`
/// 及其呈现处：右侧贴边、宽 `min(可用宽×0.9, clamp(可用宽/3, 320, 420))`、
/// 四角 28pt 连续圆角、上下边距 `fullscreenBottomPadding`、右边距
/// `controlTrailingPadding`、右侧滑入 0.12 秒、左侧 0.28 黑幕点按关闭。
/// 背景与选集抽屉同一块深色玻璃（GlassBackdrop，LP 2026-12-11
/// 定：不要底色，玻璃统一深色、和原生播放器一样）；内容强制深色
/// 并去掉自带实底（各面板的 onGlass 分支），表单/列表行改半透
/// 白，玻璃透得出来。仍走透明 cover 独立呈现层，不挂播放页
/// overlay（理由见文件头）。开合动画与选集菜单一致：0.12 秒
/// easeOut 右侧滑入、滑出，黑幕同步淡入淡出；关闭先滑出，
/// PlayerScreen 等动画完再 dismiss cover（isClosing 驱动）。
/// 底部安全区不忽略：键盘弹起时抽屉底沿跟着抬到键盘上方，
/// 输入框不被遮住。
struct PlayerSheetDrawer<Content: View>: View {
    var surfaceWidth: CGFloat
    var fullscreenBottomPadding: CGFloat
    var controlTrailingPadding: CGFloat
    /// 关闭动画进行中（PlayerScreen 的 closeSheet 置位）：抽屉滑回
    /// 右侧、黑幕淡出，动画完那边才把 activeSheet 置 nil。
    var isClosing: Bool
    var onClose: () -> Void
    @ViewBuilder var content: () -> Content

    @State private var appeared = false

    var body: some View {
        GeometryReader { proxy in
            let available = max(surfaceWidth, 360)
            let panelWidth = min(available * 0.9, min(max(available / 3, 320), 420))
            let panelShape = RoundedRectangle(cornerRadius: 28, style: .continuous)
            // 底沿总偏移与选集抽屉对齐（fullscreenBottomPadding）；
            // 键盘弹起时安全区变高，改为贴键盘上方留 8pt。
            let bottomPadding = proxy.safeAreaInsets.bottom > fullscreenBottomPadding
                ? 8
                : fullscreenBottomPadding - proxy.safeAreaInsets.bottom

            ZStack {
                Color.black.opacity(0.28)
                    .ignoresSafeArea()
                    .opacity(appeared ? 1 : 0)
                    .onTapGesture { onClose() }
                    .accessibilityLabel(String(localized: "关闭面板"))

                HStack(spacing: 0) {
                    Spacer(minLength: 0)
                    content()
                        // 深色玻璃上内容一律深色：语义色、表单、输入框、
                        // 导航栏都跟深色走，和原生播放器菜单一致；
                        // scrollContentBackground 去掉 Form/List 自带
                        // 实底，玻璃才透得出来（行底色各面板 onGlass
                        // 分支改半透白）。
                        .environment(\.colorScheme, .dark)
                        .preferredColorScheme(.dark)
                        .scrollContentBackground(.hidden)
                        .frame(width: panelWidth)
                        .frame(maxHeight: .infinity)
                        .background {
                            GlassBackdrop()
                                .clipShape(panelShape)
                        }
                        .clipShape(panelShape)
                        .shadow(color: .black.opacity(0.32), radius: 18, y: 6)
                        .padding(.top, fullscreenBottomPadding)
                        .padding(.bottom, bottomPadding)
                        .padding(.trailing, controlTrailingPadding)
                        .offset(x: appeared ? 0 : panelWidth + controlTrailingPadding + 40)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            // 滑出途中不再接点击，免得重复触发关闭或点到半截面板。
            .allowsHitTesting(!isClosing)
        }
        .ignoresSafeArea(.container, edges: [.top, .leading, .trailing])
        .onAppear {
            withAnimation(.easeOut(duration: 0.12)) {
                appeared = true
            }
        }
        .onChange(of: isClosing) { _, closing in
            guard closing else { return }
            withAnimation(.easeOut(duration: 0.12)) {
                appeared = false
            }
        }
    }
}

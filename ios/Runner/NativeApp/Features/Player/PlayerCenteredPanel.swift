//
//  PlayerCenteredPanel.swift
//  Kazumi
//
//  「更多」菜单弹窗的居中面板外壳：SwiftUI 的 sheet 在 iPhone 上
//  做不到居中六成宽，改用透明背景 fullScreenCover 里居中面板。
//  不能挂播放页 overlay：面板内容都是 NavigationStack + Form/List
//  根视图，塞进 overlay 会参与播放页布局/安全区/工具栏传播，
//  真机把播放器挤出去、面板不弹出（LP 2026-12-11）。内容本身
//  不改，只换呈现形态；关闭统一走 onClose（PlayerScreen 把
//  menu.activeSheet 置 nil，恢复播放与控制层计时在那边的
//  onChange 里等价处理）。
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

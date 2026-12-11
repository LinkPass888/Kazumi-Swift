//
//  PlayerSurfaceFeedbackViews.swift
//  Kazumi
//
//  从 PlayerScreen.swift 抽出：画面反馈那一组里能整组搬的子视图。
//  只搬「只读反馈模型 + 一个回调」的锁按钮；截图按钮不读任何
//  反馈状态、超分提示只有 10 行内联渲染，都留在 PlayerScreen 里。
//

import SwiftUI

/// 左边缘那颗：锁画面（L2 常驻工具栏层级）。
struct PlayerLockButton: View {
    var feedback: PlayerSurfaceFeedbackModel
    var hitSize: CGFloat
    var symbolSize: CGFloat
    var onToggle: () -> Void

    var body: some View {
        PlayerIconButton(hitSize: hitSize) {
            onToggle()
        } content: {
            Image(systemName: feedback.isLocked ? "lock" : "lock.open")
                .playerIcon(pointSize: symbolSize, weight: .medium)
                .foregroundStyle(.white)
        }
        .accessibilityLabel(feedback.isLocked ? String(localized: "解锁画面") : String(localized: "锁定画面"))
        .shadow(color: .black.opacity(0.35), radius: 6, y: 1)
    }
}

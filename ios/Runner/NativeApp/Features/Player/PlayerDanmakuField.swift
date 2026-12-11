//
//  PlayerDanmakuField.swift
//  Kazumi
//
//  从 PlayerScreen.swift 抽出：宽栏底栏里的弹幕输入框、能否发送
//  判定与发送/取消动作。焦点状态仍由 PlayerScreen 的 @FocusState
//  持有，以 FocusState.Binding 传入，焦点语义不变；控制层显隐
//  （showControls/scheduleControlsHide/noteInteraction/
//  showControlsBriefly）仍由 PlayerScreen 经回调处理，触发点不变。
//  版面、文案、聚焦暂停/收起续播行为一行未改。
//

import SwiftUI

/// 横屏底栏里的发弹幕：白 38% 底、圆角、13 号、右边一颗「发送」。
struct PlayerDanmakuField: View {
    var danmaku: PlayerDanmakuModel
    var surface: PlayerSurfaceModel
    var controllerPhase: PlayerController.Phase
    var danmakuFieldFocused: FocusState<Bool>.Binding
    var onShowControls: () -> Void
    var onScheduleControlsHide: () -> Void
    var onNoteInteraction: () -> Void
    var onShowControlsBriefly: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            TextField(
                "",
                text: Binding(get: { danmaku.danmakuDraft }, set: { danmaku.danmakuDraft = $0 }),
                prompt: Text("发个友善的弹幕见证当下")
                    .foregroundStyle(.white.opacity(0.7))
            )
            .font(.system(size: 13))
            .foregroundStyle(.white)
            .tint(.white)
            .focused(danmakuFieldFocused)
            .submitLabel(.send)
            .onSubmit { sendDanmaku() }
            .disabled(!danmaku.danmakuEnabled)
            .padding(.leading, 10)
            .padding(.trailing, 10)
            .onChange(of: danmakuFieldFocused.wrappedValue) { _, focused in
                if focused {
                    onShowControls()
                    if surface.isPlaying {
                        surface.pause()
                        danmaku.pausedForDanmakuInput = true
                    }
                } else {
                    if danmaku.pausedForDanmakuInput {
                        danmaku.pausedForDanmakuInput = false
                        let atEnd = surface.duration > 0
                            && surface.currentTime >= surface.duration - 0.5
                        if controllerPhase == .ready, !atEnd, !surface.isPlaying {
                            surface.play()
                        }
                    }
                    onScheduleControlsHide()
                }
            }

            Button {
                if danmakuFieldFocused.wrappedValue {
                    endDanmakuInput()
                } else {
                    sendDanmaku()
                }
            } label: {
                Text(danmakuFieldFocused.wrappedValue ? String(localized: "取消") : String(localized: "发送"))
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(
                        danmakuFieldFocused.wrappedValue || canSendDanmaku
                            ? .white
                            : .white.opacity(0.55)
                    )
                    .padding(.horizontal, 12)
                    .frame(maxHeight: .infinity)
                    .background {
                        UnevenRoundedRectangle(
                            topLeadingRadius: 0,
                            bottomLeadingRadius: 0,
                            bottomTrailingRadius: 10,
                            topTrailingRadius: 10,
                            style: .continuous
                        )
                        .fill(.black.opacity(danmaku.danmakuEnabled ? 0.18 : 0.10))
                    }
                    .contentShape(Rectangle())
            }
            .buttonStyle(PlayerPressStyle())
            .disabled(!danmakuFieldFocused.wrappedValue && !canSendDanmaku)
            .accessibilityLabel(danmakuFieldFocused.wrappedValue ? String(localized: "取消") : String(localized: "发送弹幕"))
        }
        .frame(height: 33)
        .background(.white.opacity(danmaku.danmakuEnabled ? 0.38 : 0.18),
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var canSendDanmaku: Bool {
        danmaku.danmakuEnabled && !danmaku.danmakuDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func endDanmakuInput() {
        danmakuFieldFocused.wrappedValue = false
        onNoteInteraction()
        onShowControlsBriefly()
    }

    private func sendDanmaku() {
        let text = danmaku.danmakuDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard danmaku.danmakuEnabled, !text.isEmpty else { return }
        surface.danmakuOverlay?.sendLocal(text: text)
        danmaku.danmakuDraft = ""
        danmakuFieldFocused.wrappedValue = false
        onNoteInteraction()
        onShowControlsBriefly()
    }
}

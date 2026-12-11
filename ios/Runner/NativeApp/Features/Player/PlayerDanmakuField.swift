//
//  PlayerDanmakuField.swift
//  Kazumi
//
//  宽栏底栏里的弹幕输入入口与键盘附件栏输入条
//  （LP 2026-12-11 定：点底栏输入框不再抬升，键盘正上方
//  直接显示原生输入框，右侧取消，回车发送；底栏输入框
//  右侧的发送按钮删掉）。底栏那颗只是入口/占位显示，
//  真正输入在系统键盘附件栏（.toolbar(.keyboard)）里的
//  输入框：点入口先聚焦入口把键盘与附件栏带出来，随即
//  把焦点转给附件栏输入框，底栏、进度条、按钮全部原地
//  不动。焦点状态仍由 PlayerScreen 的 @FocusState 以
//  Binding 传入表示「弹幕输入中」，控制层显隐、键盘期间
//  冻结几何、点画面收键盘都读它；入口与附件栏之间的
//  焦点转移是本视图内部的事。聚焦暂停/收起续播、草稿
//  同一份、弹幕关闭时入口禁用，口径不变。
//

import SwiftUI

/// 横屏底栏里的发弹幕入口：白 38% 底、圆角、13 号，
/// 占满原宽度，没有发送按钮。点它弹键盘，键盘上方附件栏
/// 里是真正输入的输入框与取消按钮。
struct PlayerDanmakuField: View {
    var danmaku: PlayerDanmakuModel
    var surface: PlayerSurfaceModel
    var controllerPhase: PlayerController.Phase
    var danmakuFieldFocused: FocusState<Bool>.Binding
    var onShowControls: () -> Void
    var onScheduleControlsHide: () -> Void
    var onNoteInteraction: () -> Void
    var onShowControlsBriefly: () -> Void

    /// 入口与附件栏两个输入框之间的焦点。nil 即没在输入；
    /// .entry 只是点入口后把键盘带出来的过渡态，随即转
    /// .composer，输入全程在附件栏里进行。
    private enum FieldFocus {
        case entry
        case composer
    }

    @FocusState private var focus: FieldFocus?

    private var draft: Binding<String> {
        Binding(get: { danmaku.danmakuDraft }, set: { danmaku.danmakuDraft = $0 })
    }

    var body: some View {
        TextField(
            "",
            text: draft,
            prompt: Text("发个友善的弹幕见证当下")
                .foregroundStyle(.white.opacity(0.7))
        )
        .font(.system(size: 13))
        .foregroundStyle(.white)
        .tint(.white)
        .focused($focus, equals: .entry)
        .submitLabel(.send)
        .onSubmit { sendDanmaku() }
        .disabled(!danmaku.danmakuEnabled)
        .padding(.horizontal, 10)
        .frame(height: 33)
        .background(.white.opacity(danmaku.danmakuEnabled ? 0.38 : 0.18),
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityLabel(String(localized: "发送弹幕"))
        .toolbar {
            // 只在弹幕输入中挂附件栏：五弹窗、跳秒对话框的
            // 输入框弹键盘时不串出弹幕输入条。
            if focus != nil {
                ToolbarItemGroup(placement: .keyboard) {
                    HStack(spacing: 12) {
                        TextField(
                            "",
                            text: draft,
                            prompt: Text("发个友善的弹幕见证当下")
                        )
                        .focused($focus, equals: .composer)
                        .submitLabel(.send)
                        .onSubmit { sendDanmaku() }
                        .padding(.horizontal, 10)
                        .frame(height: 36)
                        .background(.quaternary.opacity(0.5),
                                    in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                        Button(String(localized: "取消")) {
                            cancelDanmakuInput()
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .onChange(of: focus) { _, newFocus in
            switch newFocus {
            case .entry:
                beginDanmakuInput()
                // 键盘与附件栏出来后把焦点转给附件栏输入框；
                // 转移前用户已收键盘（focus 变 nil）就不转。
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(100))
                    if focus == .entry {
                        focus = .composer
                    }
                }
            case .composer:
                danmakuFieldFocused.wrappedValue = true
            case nil:
                endDanmakuInput()
            }
        }
        .onChange(of: danmakuFieldFocused.wrappedValue) { _, composing in
            // PlayerScreen 侧收键盘（点画面空白）时把内部
            // 焦点一并清掉；本视图自己结束输入时 focus 已是
            // nil，这里不会重复触发结束逻辑。
            if !composing, focus != nil {
                focus = nil
            }
        }
    }

    private func beginDanmakuInput() {
        danmakuFieldFocused.wrappedValue = true
        onShowControls()
        if surface.isPlaying {
            surface.pause()
            danmaku.pausedForDanmakuInput = true
        }
    }

    private func endDanmakuInput() {
        danmakuFieldFocused.wrappedValue = false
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

    /// 附件栏取消：清空草稿并取消输入（收键盘走焦点 nil，
    /// 续播在 endDanmakuInput 里统一处理）。
    private func cancelDanmakuInput() {
        danmaku.danmakuDraft = ""
        focus = nil
        onNoteInteraction()
        onShowControlsBriefly()
    }

    /// 回车发送：发完清空草稿并收键盘。草稿为空时回车
    /// 不发送也不收键盘，留在输入态。
    private func sendDanmaku() {
        let text = danmaku.danmakuDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard danmaku.danmakuEnabled, !text.isEmpty else { return }
        surface.danmakuOverlay?.sendLocal(text: text)
        danmaku.danmakuDraft = ""
        focus = nil
        onNoteInteraction()
        onShowControlsBriefly()
    }
}

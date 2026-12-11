//
//  PlayerDanmakuField.swift
//  Kazumi
//
//  宽栏底栏里的弹幕输入入口与键盘附件栏输入条
//  （LP 2026-12-11 定：点底栏输入框不再抬升，键盘正上方
//  直接显示输入框，右侧取消，回车发送；底栏输入框右侧
//  的发送按钮删掉）。
//
//  入口与附件栏整套走 UIKit，不用 SwiftUI 的
//  .toolbar(.keyboard)：播放状态每 250ms 刷新一拍 SwiftUI
//  视图，键盘附件栏里的 SwiftUI 按钮会被反复重建，点按
//  落在重建间隙就被吞，真机表现为「取消要点很多次才收
//  键盘」——和当年菜单换 UIKit（见 SystemMenuButton）是
//  同一个原因。UIKit 的 UITextField + inputAccessoryView
//  由系统持有，不随 SwiftUI 刷新重建，点一次必中。
//
//  第一响应者只有一个，就是底栏入口输入框本身，绝不转移：
//  上一版点入口后下一拍把第一响应者转给附件栏输入框，
//  但那一拍附件栏还没进窗口层级，becomeFirstResponder
//  落空、入口却已被系统 resign，没有任何第一响应者，
//  键盘直接不出来（LP 2026-12-12 真机）。现在输入全程
//  在入口框里进行，附件栏里的输入框只是草稿镜像显示，
//  不接受触摸、不抢焦点；点入口键盘一次必出。
//
//  附件栏样式恢复上一版（LP 2026-12-12 定）：强制深色
//  材质、半透白底输入框、白字，右侧取消按钮白字。附件栏
//  只挂在入口输入框上，五弹窗、跳秒对话框的输入框弹键盘时
//  不串出弹幕输入条。输入中状态由 PlayerScreen 的普通
//  @State 以 Binding 传入，控制层显隐、键盘期间冻结
//  几何、点画面收键盘都读它；不用 @FocusState，免得
//  SwiftUI 焦点系统和 UIKit 第一响应者打架。聚焦暂停/
//  收起续播、草稿同一份、弹幕关闭时入口禁用，口径不变。
//

import SwiftUI
import UIKit

/// 横屏底栏里的发弹幕入口：白 38% 底、圆角、13 号，
/// 占满原宽度，没有发送按钮。点它弹键盘，键盘上方附件栏
/// 输入框镜像草稿，右侧取消。
struct PlayerDanmakuField: View {
    var danmaku: PlayerDanmakuModel
    var surface: PlayerSurfaceModel
    var controllerPhase: PlayerController.Phase
    var danmakuFieldFocused: Binding<Bool>
    var onShowControls: () -> Void
    var onScheduleControlsHide: () -> Void
    var onNoteInteraction: () -> Void
    var onShowControlsBriefly: () -> Void

    var body: some View {
        DanmakuEntryField(
            draft: danmaku.danmakuDraft,
            isEnabled: danmaku.danmakuEnabled,
            isComposing: danmakuFieldFocused.wrappedValue,
            onDraftChange: { danmaku.danmakuDraft = $0 },
            onBegin: beginDanmakuInput,
            onEnd: endDanmakuInput,
            onCancel: cancelDanmakuInput,
            onSend: sendDanmaku
        )
        .frame(height: 33)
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

    /// 附件栏取消：清空草稿并取消输入（收键盘由入口
    /// 输入框 resign 第一响应者完成，续播在
    /// endDanmakuInput 里统一处理）。
    private func cancelDanmakuInput() {
        danmaku.danmakuDraft = ""
        onNoteInteraction()
        onShowControlsBriefly()
    }

    /// 回车发送：发完清空草稿并收键盘。草稿为空时回车
    /// 不发送也不收键盘，留在输入态（返回 false）。
    private func sendDanmaku() -> Bool {
        let text = danmaku.danmakuDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard danmaku.danmakuEnabled, !text.isEmpty else { return false }
        surface.danmakuOverlay?.sendLocal(text: text)
        danmaku.danmakuDraft = ""
        onNoteInteraction()
        onShowControlsBriefly()
        return true
    }
}

/// UIKit 入口输入框 + 键盘附件栏（镜像输入框 + 取消）。
/// 控件只建一次，SwiftUI 每 250ms 刷新只更新
/// 草稿镜像与回调，不重建控件，点按不会被吞。
private struct DanmakuEntryField: UIViewRepresentable {
    var draft: String
    var isEnabled: Bool
    /// PlayerScreen 侧的「弹幕输入中」。点画面空白收键盘
    /// 时它先变 false，这里据此 resign 第一响应者。
    var isComposing: Bool
    var onDraftChange: (String) -> Void
    var onBegin: () -> Void
    var onEnd: () -> Void
    var onCancel: () -> Void
    /// 返回 true 表示已发送，收键盘；false 留在输入态。
    var onSend: () -> Bool

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UITextField {
        let coordinator = context.coordinator
        coordinator.apply(self)

        let entry = UITextField()
        entry.font = .systemFont(ofSize: 13)
        entry.textColor = .white
        entry.tintColor = .white
        entry.backgroundColor = UIColor.white.withAlphaComponent(0.38)
        entry.layer.cornerRadius = 10
        entry.layer.cornerCurve = .continuous
        entry.clipsToBounds = true
        entry.leftView = UIView(frame: CGRect(x: 0, y: 0, width: 10, height: 1))
        entry.leftViewMode = .always
        entry.rightView = UIView(frame: CGRect(x: 0, y: 0, width: 10, height: 1))
        entry.rightViewMode = .always
        entry.attributedPlaceholder = NSAttributedString(
            string: String(localized: "发个友善的弹幕见证当下"),
            attributes: [.foregroundColor: UIColor.white.withAlphaComponent(0.7)]
        )
        entry.returnKeyType = .send
        // 键盘与附件栏一律强制深色，与五弹窗/选集抽屉一致，
        // 不跟 App/系统浅色走（LP 2026-12-12）。
        entry.keyboardAppearance = .dark
        entry.accessibilityLabel = String(localized: "发送弹幕")
        entry.setContentHuggingPriority(.defaultLow, for: .horizontal)
        entry.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        entry.delegate = coordinator
        entry.addTarget(
            coordinator,
            action: #selector(Coordinator.draftChanged(_:)),
            for: .editingChanged
        )
        entry.inputAccessoryView = coordinator.makeAccessoryBar()
        coordinator.entryField = entry
        return entry
    }

    func updateUIView(_ entry: UITextField, context: Context) {
        let coordinator = context.coordinator
        coordinator.apply(self)

        entry.isEnabled = isEnabled
        entry.backgroundColor = UIColor.white
            .withAlphaComponent(isEnabled ? 0.38 : 0.18)
        // 草稿镜像：附件栏输入框同步显示；入口正在编辑时
        // 不回写入口，免得光标被打回。
        if !entry.isFirstResponder, entry.text != draft {
            entry.text = draft
        }
        if let mirror = coordinator.mirrorField, mirror.text != draft {
            mirror.text = draft
        }
        // PlayerScreen 侧收键盘（点画面空白）：resign 第一
        // 响应者，结束逻辑走 delegate 统一处理。
        if !isComposing {
            coordinator.resignIfComposing()
        }
    }

    @MainActor
    final class Coordinator: NSObject, UITextFieldDelegate {
        weak var entryField: UITextField?
        private(set) weak var mirrorField: UITextField?

        private var onDraftChange: (String) -> Void = { _ in }
        private var onBegin: () -> Void = {}
        private var onEnd: () -> Void = {}
        private var onCancel: () -> Void = {}
        private var onSend: () -> Bool = { false }

        /// 已进入输入态（begin 已报、end 未报），防重复报。
        private var isComposing = false

        func apply(_ field: DanmakuEntryField) {
            onDraftChange = field.onDraftChange
            onBegin = field.onBegin
            onEnd = field.onEnd
            onCancel = field.onCancel
            onSend = field.onSend
        }

        /// 键盘正上方的附件栏：强制深色材质、半透白底
        /// 圆角输入框镜像草稿（白字，不接受触摸、不抢
        /// 焦点），右侧取消按钮白字、热区 64×44 点一次
        /// 必中。整条由系统 inputAccessoryView 持有，
        /// 随键盘同进同退。
        func makeAccessoryBar() -> UIView {
            let bar = UIVisualEffectView(
                effect: UIBlurEffect(style: .systemMaterial)
            )
            bar.frame = CGRect(x: 0, y: 0, width: 0, height: 56)
            bar.autoresizingMask = .flexibleWidth
            // 附件栏强制深色（LP 2026-12-12）：材质、输入框、
            // 文字、占位、取消全按深色口径，与五弹窗/选集抽屉
            // 一致，App 浅色时也深色。override 只罩附件栏自身，
            // 键盘靠 keyboardAppearance 钉深色。
            bar.overrideUserInterfaceStyle = .dark

            let mirror = UITextField()
            mirror.font = .systemFont(ofSize: 15)
            mirror.textColor = .white
            mirror.tintColor = .white
            mirror.keyboardAppearance = .dark
            // 半透白底，与抽屉 glassSurface（白 8%）同口径，
            // 不用随外观变的 tertiarySystemFill。
            mirror.backgroundColor = UIColor.white.withAlphaComponent(0.08)
            mirror.layer.cornerRadius = 10
            mirror.layer.cornerCurve = .continuous
            mirror.clipsToBounds = true
            mirror.leftView = UIView(frame: CGRect(x: 0, y: 0, width: 10, height: 1))
            mirror.leftViewMode = .always
            mirror.rightView = UIView(frame: CGRect(x: 0, y: 0, width: 10, height: 1))
            mirror.rightViewMode = .always
            mirror.attributedPlaceholder = NSAttributedString(
                string: String(localized: "发个友善的弹幕见证当下"),
                attributes: [.foregroundColor: UIColor.white.withAlphaComponent(0.55)]
            )
            // 只镜像显示：触摸穿透回键盘/附件栏，焦点永远
            // 在入口框，第一响应者不转移。
            mirror.isUserInteractionEnabled = false
            mirror.accessibilityElementsHidden = true
            mirror.translatesAutoresizingMaskIntoConstraints = false

            var cancelConfiguration = UIButton.Configuration.plain()
            cancelConfiguration.title = String(localized: "取消")
            cancelConfiguration.baseForegroundColor = .white
            let cancel = UIButton(configuration: cancelConfiguration)
            cancel.translatesAutoresizingMaskIntoConstraints = false
            cancel.addAction(
                UIAction { [weak self] _ in
                    MainActor.assumeIsolated {
                        self?.cancelTapped()
                    }
                },
                for: .touchUpInside
            )

            bar.contentView.addSubview(mirror)
            bar.contentView.addSubview(cancel)
            NSLayoutConstraint.activate([
                mirror.leadingAnchor.constraint(
                    equalTo: bar.contentView.leadingAnchor, constant: 12
                ),
                mirror.centerYAnchor.constraint(
                    equalTo: bar.contentView.centerYAnchor
                ),
                mirror.heightAnchor.constraint(equalToConstant: 36),
                cancel.leadingAnchor.constraint(
                    equalTo: mirror.trailingAnchor, constant: 4
                ),
                cancel.trailingAnchor.constraint(
                    equalTo: bar.contentView.trailingAnchor, constant: -4
                ),
                cancel.centerYAnchor.constraint(
                    equalTo: bar.contentView.centerYAnchor
                ),
                cancel.widthAnchor.constraint(greaterThanOrEqualToConstant: 64),
                cancel.heightAnchor.constraint(equalToConstant: 44),
            ])
            mirrorField = mirror
            return bar
        }

        func resignIfComposing() {
            guard isComposing, entryField?.isFirstResponder == true else { return }
            entryField?.resignFirstResponder()
        }

        @objc func draftChanged(_ sender: UITextField) {
            mirrorField?.text = sender.text
            onDraftChange(sender.text ?? "")
        }

        private func cancelTapped() {
            onCancel()
            mirrorField?.text = ""
            entryField?.text = ""
            entryField?.resignFirstResponder()
        }

        // MARK: - UITextFieldDelegate

        func textFieldDidBeginEditing(_ textField: UITextField) {
            guard !isComposing else { return }
            isComposing = true
            onBegin()
        }

        func textFieldDidEndEditing(_ textField: UITextField) {
            guard isComposing else { return }
            isComposing = false
            onEnd()
        }

        func textFieldShouldReturn(_ textField: UITextField) -> Bool {
            if onSend() {
                mirrorField?.text = ""
                textField.text = ""
                textField.resignFirstResponder()
            }
            return false
        }
    }
}

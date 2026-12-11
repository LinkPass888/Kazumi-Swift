//
//  PlayerDanmakuField.swift
//  Kazumi
//
//  宽栏底栏里的弹幕输入入口与键盘附件栏输入条
//  （LP 2026-12-11 定：点底栏输入框不再抬升，键盘正上方
//  直接显示原生输入框，右侧取消，回车发送；底栏输入框
//  右侧的发送按钮删掉）。
//
//  入口与附件栏整套走 UIKit，不用 SwiftUI 的
//  .toolbar(.keyboard)：播放状态每 250ms 刷新一拍 SwiftUI
//  视图，键盘附件栏里的 SwiftUI 按钮会被反复重建，点按
//  落在重建间隙就被吞，真机表现为「取消要点很多次才收
//  键盘」——和当年菜单换 UIKit（见 SystemMenuButton）是
//  同一个原因。UIKit 的 UITextField + inputAccessoryView
//  由系统持有，不随 SwiftUI 刷新重建，点一次必中。
//
//  底栏那颗只是入口/占位显示：点它成为第一响应者把键盘
//  与附件栏带出来，随即把第一响应者转给附件栏输入框，
//  输入全程在附件栏里进行，底栏、进度条、按钮全部原地
//  不动。附件栏只挂在入口输入框上，五弹窗、跳秒对话框
//  的输入框弹键盘时不串出弹幕输入条。焦点状态仍由
//  PlayerScreen 的 @FocusState 以 Binding 传入表示「弹幕
//  输入中」，控制层显隐、键盘期间冻结几何、点画面收键盘
//  都读它。聚焦暂停/收起续播、草稿同一份、弹幕关闭时
//  入口禁用，口径不变。
//

import SwiftUI
import UIKit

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

    /// 附件栏取消：清空草稿并取消输入（收键盘由附件栏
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

/// UIKit 入口输入框 + 键盘附件栏（附件栏输入框 + 取消）。
/// 两个输入框与附件栏只建一次，SwiftUI 每 250ms 刷新只
/// 更新草稿镜像与回调，不重建控件，点按不会被吞。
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
    /// 返回 true 表示已发送，附件栏收键盘；false 留在输入态。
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
        // 草稿镜像：输入在附件栏进行，底栏入口同步显示；
        // 正在编辑的那个框不回写，免得光标被打回。
        if !entry.isFirstResponder, entry.text != draft {
            entry.text = draft
        }
        if let composer = coordinator.composerField,
           !composer.isFirstResponder, composer.text != draft {
            composer.text = draft
        }
        // PlayerScreen 侧收键盘（点画面空白）：把第一响应者
        // 一并 resign，结束逻辑走 delegate 统一处理。
        if !isComposing {
            coordinator.resignIfComposing()
        }
    }

    @MainActor
    final class Coordinator: NSObject, UITextFieldDelegate {
        weak var entryField: UITextField?
        private(set) weak var composerField: UITextField?

        private var onDraftChange: (String) -> Void = { _ in }
        private var onBegin: () -> Void = {}
        private var onEnd: () -> Void = {}
        private var onCancel: () -> Void = {}
        private var onSend: () -> Bool = { false }

        /// 入口 → 附件栏转移第一响应者期间，入口的
        /// didEndEditing 不算结束输入。
        private var isTransferring = false
        /// 已进入输入态（begin 已报、end 未报），防重复报。
        private var isComposing = false
        /// PlayerScreen 侧最新口径。转移那一拍里用户点画面
        /// 收键盘时它先变 false，转移任务据此放弃转入附件栏。
        private var externalComposing = false

        func apply(_ field: DanmakuEntryField) {
            externalComposing = field.isComposing
            onDraftChange = field.onDraftChange
            onBegin = field.onBegin
            onEnd = field.onEnd
            onCancel = field.onCancel
            onSend = field.onSend
        }

        /// 键盘正上方的附件栏：圆角输入框 + 右侧取消按钮，
        /// 取消热区 64×44，点一次必中。整条由系统
        /// inputAccessoryView 持有，随键盘同进同退。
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

            let composer = UITextField()
            composer.font = .systemFont(ofSize: 15)
            composer.textColor = .white
            composer.tintColor = .white
            composer.keyboardAppearance = .dark
            // 半透白底，与抽屉 glassSurface（白 8%）同口径，
            // 不用随外观变的 tertiarySystemFill。
            composer.backgroundColor = UIColor.white.withAlphaComponent(0.08)
            composer.layer.cornerRadius = 10
            composer.layer.cornerCurve = .continuous
            composer.clipsToBounds = true
            composer.leftView = UIView(frame: CGRect(x: 0, y: 0, width: 10, height: 1))
            composer.leftViewMode = .always
            composer.rightView = UIView(frame: CGRect(x: 0, y: 0, width: 10, height: 1))
            composer.rightViewMode = .always
            composer.attributedPlaceholder = NSAttributedString(
                string: String(localized: "发个友善的弹幕见证当下"),
                attributes: [.foregroundColor: UIColor.white.withAlphaComponent(0.55)]
            )
            composer.returnKeyType = .send
            composer.delegate = self
            composer.addTarget(
                self,
                action: #selector(draftChanged(_:)),
                for: .editingChanged
            )
            composer.translatesAutoresizingMaskIntoConstraints = false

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

            bar.contentView.addSubview(composer)
            bar.contentView.addSubview(cancel)
            NSLayoutConstraint.activate([
                composer.leadingAnchor.constraint(
                    equalTo: bar.contentView.leadingAnchor, constant: 12
                ),
                composer.centerYAnchor.constraint(
                    equalTo: bar.contentView.centerYAnchor
                ),
                composer.heightAnchor.constraint(equalToConstant: 36),
                cancel.leadingAnchor.constraint(
                    equalTo: composer.trailingAnchor, constant: 4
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
            composerField = composer
            return bar
        }

        func resignIfComposing() {
            guard isComposing, !isTransferring else { return }
            if composerField?.isFirstResponder == true {
                composerField?.resignFirstResponder()
            } else if entryField?.isFirstResponder == true {
                entryField?.resignFirstResponder()
            }
        }

        @objc func draftChanged(_ sender: UITextField) {
            onDraftChange(sender.text ?? "")
        }

        private func cancelTapped() {
            onCancel()
            composerField?.text = ""
            entryField?.text = ""
            composerField?.resignFirstResponder()
        }

        // MARK: - UITextFieldDelegate

        func textFieldDidBeginEditing(_ textField: UITextField) {
            if !isComposing {
                isComposing = true
                externalComposing = true
                onBegin()
            }
            // 入口只是把键盘与附件栏带出来，输入转到附件栏
            // 输入框。下一拍再转，等附件栏进层级；UIKit 内
            // 部转移不靠延迟猜时，失败也只是留在入口输入。
            if textField === entryField {
                isTransferring = true
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if self.isComposing, self.externalComposing,
                       self.entryField?.isFirstResponder == true {
                        // 转移期间入口的 didEndEditing 先于附件栏
                        // 成为第一响应者到达，isTransferring 要
                        // 等 becomeFirstResponder 返回后才清。
                        self.composerField?.becomeFirstResponder()
                    }
                    self.isTransferring = false
                    if !self.externalComposing {
                        self.resignIfComposing()
                    }
                }
            }
        }

        func textFieldDidEndEditing(_ textField: UITextField) {
            // 入口 → 附件栏转移中的结束不算；附件栏（或转移
            // 失败留在入口）真正结束才报 end。
            guard isComposing, !isTransferring else { return }
            if textField === entryField,
               composerField?.isFirstResponder == true {
                return
            }
            isComposing = false
            onEnd()
        }

        func textFieldShouldReturn(_ textField: UITextField) -> Bool {
            if onSend() {
                textField.text = ""
                textField.resignFirstResponder()
            }
            return false
        }
    }
}

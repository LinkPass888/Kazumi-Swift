//
//  PictureInPictureController.swift
//  Kazumi
//
//  AetherEngine 画中画：native 路线用引擎的 AVPlayerLayer 建系统 PiP，
//  software 路线（超分等）用引擎的 softwarePiPSource。路线中途会变，
//  控制器订阅 videoRoute/softwarePiPSource 动态换内容源。
//

import AetherEngine
import AVFoundation
import AVKit
import Combine
import UIKit

@MainActor
final class PictureInPictureController: NSObject {
    enum Settlement: Equatable {
        case active
        case backgroundFallback(String)
        case stoppedInBackground
        case foreground
    }

    var onSettlement: ((Settlement) -> Void)?
    var onActiveChanged: ((Bool) -> Void)?
    /// 手动按钮等不到可开启窗口或被系统拒绝时的提示（前台，不走后台策略）。
    var onManualStartUnavailable: (() -> Void)?
    private(set) var isActive = false
    private var manualStartTask: Task<Void, Never>?

    private weak var surface: PlayerSurfaceModel?
    private weak var engine: AetherPlayerEngine?
    private var pipController: AVPictureInPictureController?
    // 退役的 controller 不能立即释放：AVKit 内部对 sample buffer layer 的
    // KVO 观察在释放瞬间可能回调到已释放的 layer（真机野指针崩溃）。
    // 先关自动启动、摘 delegate，再延迟释放让系统观察收尾。
    private var retiredControllers: [AVPictureInPictureController] = []
    private var currentSourceIdentity: ObjectIdentifier?
    private var cancellables: Set<AnyCancellable> = []
    private var automaticStartAllowed = false
    private var contentIsPrimaryAndPlaying = false
    private var backgroundStartPending = false
    private var foregroundCloseRequested = false

    var isPictureInPictureActive: Bool {
        pipController?.isPictureInPictureActive == true
    }

    var hasOngoingPictureInPicture: Bool {
        isActive || isPictureInPictureActive || backgroundStartPending
    }

    /// 手动开启/关闭：有窗口就关；没有窗口就等系统确认可开启（最多约 1.5 秒）后拉起。
    /// 返回 false 表示当前还没有可用的内容源（控制器未建好）。
    @discardableResult
    func toggleManualPictureInPicture() -> Bool {
        if isActive || isPictureInPictureActive {
            manualStartTask?.cancel()
            manualStartTask = nil
            backgroundStartPending = false
            pipController?.stopPictureInPicture()
            return true
        }
        guard !backgroundStartPending, manualStartTask == nil else { return true }
        guard pipController != nil else { return false }
        manualStartTask = Task { @MainActor [weak self] in
            for _ in 0..<15 {
                if Task.isCancelled { break }
                guard let self else { return }
                if let pip = self.pipController, pip.isPictureInPicturePossible {
                    self.manualStartTask = nil
                    pip.startPictureInPicture()
                    return
                }
                try? await Task.sleep(for: .milliseconds(100))
            }
            guard let self else { return }
            self.manualStartTask = nil
            if !Task.isCancelled, !self.isActive, !self.isPictureInPictureActive {
                self.onManualStartUnavailable?()
            }
        }
        return true
    }

    func setAutomaticStartAllowed(_ allowed: Bool) {
        automaticStartAllowed = allowed
        refreshAutomaticStart()
    }

    func setPlaying(_ playing: Bool) {
        contentIsPrimaryAndPlaying = playing
        refreshAutomaticStart()
    }

    func prepare(engine: AetherPlayerEngine?, surface: PlayerSurfaceModel) {
        self.surface = surface
        contentIsPrimaryAndPlaying = surface.isPlaying
        guard let engine else { return }
        if self.engine !== engine {
            manualStartTask?.cancel()
            manualStartTask = nil
            self.engine = engine
            cancellables.removeAll()
            // 路线/source 变化时重建内容源（software source 每次变化都要重建 controller）。
            engine.engine.$softwarePiPSource
                .sink { [weak self] _ in self?.rebuildControllerIfNeeded() }
                .store(in: &cancellables)
            engine.engine.$videoRoute
                .sink { [weak self] _ in self?.rebuildControllerIfNeeded() }
                .store(in: &cancellables)
            engine.engine.$currentAVPlayer
                .sink { [weak self] _ in self?.rebuildControllerIfNeeded() }
                .store(in: &cancellables)
        }
        rebuildControllerIfNeeded()
        refreshAutomaticStart()
    }

    private func rebuildControllerIfNeeded() {
        guard let engine, !isPictureInPictureActive, !backgroundStartPending else { return }
        let aether = engine.engine
        // 内容源没变就不重建：三个 publisher 每次变化都会触发，
        // 反复建/毁 controller 是 AVKit 观察野指针的来源。
        let identity: ObjectIdentifier?
        if let source = aether.softwarePiPSource {
            identity = ObjectIdentifier(source)
        } else if let layer = aether.nativePlayerLayer {
            identity = ObjectIdentifier(layer)
        } else {
            identity = nil
        }
        guard identity != currentSourceIdentity || pipController == nil else {
            refreshAutomaticStart()
            return
        }
        currentSourceIdentity = identity
        let next: AVPictureInPictureController?
        if let source = aether.softwarePiPSource {
            next = source.makePictureInPictureController()
        } else if let layer = aether.nativePlayerLayer {
            next = AVPictureInPictureController(
                contentSource: .init(playerLayer: layer)
            )
        } else {
            next = nil
        }
        retireCurrentController()
        guard let next else { return }
        next.delegate = self
        pipController = next
        refreshAutomaticStart()
    }

    private func retireCurrentController() {
        guard let old = pipController else { return }
        pipController = nil
        old.delegate = nil
        if #available(iOS 14.2, *) {
            old.canStartPictureInPictureAutomaticallyFromInline = false
        }
        retiredControllers.append(old)
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(5))
            self?.retiredControllers.removeAll { $0 === old }
        }
    }

    private func refreshAutomaticStart() {
        guard let pipController else { return }
        if #available(iOS 14.2, *) {
            pipController.canStartPictureInPictureAutomaticallyFromInline =
                automaticStartAllowed && contentIsPrimaryAndPlaying
        }
    }

    func handleBackground(engine: AetherPlayerEngine?, surface: PlayerSurfaceModel) {
        self.surface = surface
        if isPictureInPictureActive || isActive {
            return
        }
        guard automaticStartAllowed else {
            onSettlement?(.backgroundFallback("自动设置关闭"))
            return
        }
        guard surface.isPlaying else {
            onSettlement?(.backgroundFallback("内容未在播放"))
            return
        }
        prepare(engine: engine, surface: surface)
        guard let pipController, pipController.isPictureInPicturePossible else {
            onSettlement?(.backgroundFallback("画中画内容源不可用"))
            return
        }
        backgroundStartPending = true
        pipController.startPictureInPicture()
        // 有界启动窗口：系统没在窗口内真正启动就走后台兜底策略。
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard let self, self.backgroundStartPending else { return }
            self.backgroundStartPending = false
            if !self.isPictureInPictureActive, !self.isActive {
                self.onSettlement?(.backgroundFallback("画中画启动超时"))
            }
        }
    }

    func handleForeground() {
        foregroundCloseRequested = true
        if isPictureInPictureActive {
            pipController?.stopPictureInPicture()
        } else {
            backgroundStartPending = false
            onSettlement?(.foreground)
            if let engine, let surface {
                prepare(engine: engine, surface: surface)
            }
        }
    }

    func teardown() {
        manualStartTask?.cancel()
        manualStartTask = nil
        backgroundStartPending = false
        if isPictureInPictureActive {
            pipController?.stopPictureInPicture()
        }
        retireCurrentController()
        currentSourceIdentity = nil
        cancellables.removeAll()
        engine?.engine.pictureInPictureActive = false
        engine = nil
        surface = nil
        isActive = false
        onActiveChanged?(false)
        onActiveChanged = nil
        onSettlement = nil
        onManualStartUnavailable = nil
    }
}

extension PictureInPictureController: AVPictureInPictureControllerDelegate {
    // AVPictureInPictureControllerDelegate 的回调在主线程触发，
    // 但协议本身非隔离；用 nonisolated + assumeIsolated 桥接，
    // 避免 conformance 跨隔离域的编译错误。
    nonisolated func pictureInPictureControllerWillStartPictureInPicture(
        _ pictureInPictureController: AVPictureInPictureController
    ) {
        MainActor.assumeIsolated {
            backgroundStartPending = false
            engine?.engine.pictureInPictureActive = true
            engine?.engine.setNativeSubtitleRendering(true)
        }
    }

    nonisolated func pictureInPictureControllerDidStartPictureInPicture(
        _ pictureInPictureController: AVPictureInPictureController
    ) {
        MainActor.assumeIsolated {
            manualStartTask = nil
            isActive = true
            onActiveChanged?(true)
            onSettlement?(.active)
        }
    }

    nonisolated func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        failedToStartPictureInPictureWithError error: Error
    ) {
        MainActor.assumeIsolated {
            backgroundStartPending = false
            manualStartTask = nil
            engine?.engine.pictureInPictureActive = false
            engine?.engine.setNativeSubtitleRendering(false)
            KazumiLogBuffer.player("画中画启动失败：\(error.localizedDescription)")
            if UIApplication.shared.applicationState == .background {
                onSettlement?(.backgroundFallback("画中画启动失败"))
            } else {
                // 前台手动开启失败只提示，不能按后台策略锁渲染或暂停。
                onManualStartUnavailable?()
            }
        }
    }

    nonisolated func pictureInPictureControllerWillStopPictureInPicture(
        _ pictureInPictureController: AVPictureInPictureController
    ) {
        MainActor.assumeIsolated {
            engine?.engine.pictureInPictureActive = false
            engine?.engine.setNativeSubtitleRendering(false)
        }
    }

    nonisolated func pictureInPictureControllerDidStopPictureInPicture(
        _ pictureInPictureController: AVPictureInPictureController
    ) {
        MainActor.assumeIsolated {
            isActive = false
            onActiveChanged?(false)
            if foregroundCloseRequested {
                foregroundCloseRequested = false
                onSettlement?(.foreground)
            } else if UIApplication.shared.applicationState == .background {
                onSettlement?(.stoppedInBackground)
            } else {
                onSettlement?(.foreground)
            }
            rebuildControllerIfNeeded()
            refreshAutomaticStart()
        }
    }

    nonisolated func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void
    ) {
        MainActor.assumeIsolated {
            foregroundCloseRequested = true
        }
        completionHandler(true)
    }
}

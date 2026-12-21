//
//  AetherPlayerContainer.swift
//  Kazumi
//
//  把 AetherEngine 的画面接进 SwiftUI，并叠弹幕与内嵌字幕。
//  只换画面这一层：控制栏、手势、选集、截图全是自己写的 SwiftUI。
//

import AetherEngine
import AVFoundation
import Combine
import Foundation
import Network
import SwiftUI
import UIKit

// MARK: - 画面

/// 画面 + 弹幕 + 字幕叠在一起的那块 UIView。
final class AetherHostView: UIView, UIPointerInteractionDelegate {
    let playerView = AetherPlayerView()
    let overlay = DanmakuOverlayView()
    let subtitleLabel = UILabel()
    /// videoGravity 在引擎上不在视图上，填充方式变化经此回调交给引擎。
    var onVideoGravity: ((AVLayerVideoGravity) -> Void)?

    private var videoSize: CGSize = .zero
    private var fillMode: AetherPlayerContainer.FillMode = .fit
    private var danmakuTopInset: CGFloat = 0
    private var hidesPointer = false
    private lazy var pointerInteraction = UIPointerInteraction(delegate: self)

    private var overlayLeading: NSLayoutConstraint!
    private var overlayTop: NSLayoutConstraint!
    private var overlayWidth: NSLayoutConstraint!
    private var overlayHeight: NSLayoutConstraint!

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        addInteraction(pointerInteraction)
        playerView.translatesAutoresizingMaskIntoConstraints = false
        overlay.translatesAutoresizingMaskIntoConstraints = false
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        subtitleLabel.numberOfLines = 0
        subtitleLabel.textAlignment = .center
        subtitleLabel.textColor = .white
        subtitleLabel.font = .systemFont(ofSize: 17, weight: .semibold)
        subtitleLabel.shadowColor = UIColor.black.withAlphaComponent(0.85)
        subtitleLabel.shadowOffset = CGSize(width: 0, height: 1)
        subtitleLabel.isUserInteractionEnabled = false
        addSubview(playerView)
        addSubview(overlay)
        addSubview(subtitleLabel)
        overlayLeading = overlay.leadingAnchor.constraint(equalTo: leadingAnchor)
        overlayTop = overlay.topAnchor.constraint(equalTo: topAnchor)
        overlayWidth = overlay.widthAnchor.constraint(equalToConstant: 0)
        overlayHeight = overlay.heightAnchor.constraint(equalToConstant: 0)
        NSLayoutConstraint.activate([
            playerView.leadingAnchor.constraint(equalTo: leadingAnchor),
            playerView.trailingAnchor.constraint(equalTo: trailingAnchor),
            playerView.topAnchor.constraint(equalTo: topAnchor),
            playerView.bottomAnchor.constraint(equalTo: bottomAnchor),
            // 弹幕只贴在「视频矩形」里，不铺到黑边上。
            overlayLeading,
            overlayTop,
            overlayWidth,
            overlayHeight,
            subtitleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 24),
            subtitleLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -24),
            subtitleLabel.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -28),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func updateVideoLayout(
        videoSize: CGSize,
        fillMode: AetherPlayerContainer.FillMode,
        danmakuTopInset: CGFloat
    ) {
        let geometryChanged = videoSize != self.videoSize || fillMode != self.fillMode
        let insetChanged = danmakuTopInset != self.danmakuTopInset
        guard geometryChanged || insetChanged else { return }
        self.videoSize = videoSize
        self.fillMode = fillMode
        self.danmakuTopInset = danmakuTopInset
        switch fillMode {
        case .fit: onVideoGravity?(.resizeAspect)
        case .crop: onVideoGravity?(.resizeAspectFill)
        case .stretch: onVideoGravity?(.resize)
        }
        setNeedsLayout()
    }

    func updatePointerHidden(_ hidden: Bool) {
        guard hidden != hidesPointer else { return }
        hidesPointer = hidden
        pointerInteraction.invalidate()
    }

    func pointerInteraction(
        _ interaction: UIPointerInteraction,
        styleFor region: UIPointerRegion
    ) -> UIPointerStyle? {
        hidesPointer ? .hidden() : nil
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let rect = fillMode.videoRect(in: bounds, videoSize: videoSize)
        let inset = max(0, danmakuTopInset - rect.minY)
        let top = rect.minY + inset
        let height = max(0, rect.height * 0.8 - inset)
        if overlayLeading.constant != rect.minX { overlayLeading.constant = rect.minX }
        if overlayTop.constant != top { overlayTop.constant = top }
        if overlayWidth.constant != rect.width { overlayWidth.constant = rect.width }
        if overlayHeight.constant != height { overlayHeight.constant = height }
    }
}

// MARK: - SwiftUI 容器

struct AetherPlayerContainer: UIViewRepresentable {
    let url: URL
    let referer: String?
    let userAgent: String?
    let cookie: String?
    let proxyURL: String?
    let superResolutionMode: SuperResolutionMode
    let fillMode: FillMode
    let danmaku: [DanmakuComment]
    let danmakuStyle: DanmakuOverlayView.Style
    let danmakuPlaybackRate: Double
    let danmakuTopInset: CGFloat
    var hidesPointer: Bool = false
    let lowMemoryMode: LowMemoryMode
    let surface: PlayerSurfaceModel

    enum FillMode {
        case fit
        case crop
        case stretch
    }

    private func cacheSizeForPolicy() -> Int {
        PlaybackCachePolicy.bytes(
            mode: lowMemoryMode,
            isMetered: MeteredNetworkMonitor.shared.isMetered,
            isLocalPlayback: url.isFileURL
        )
    }

    func makeUIView(context: Context) -> AetherHostView {
        let host = AetherHostView()
        let engine: AetherPlayerEngine
        do {
            engine = try AetherPlayerEngine()
        } catch {
            KazumiLogBuffer.player("AetherEngine 创建失败：\(error.localizedDescription)")
            surface.errorMessage = String(localized: "播放器初始化失败")
            return host
        }
        engine.hostView = host
        host.onVideoGravity = { [weak engine] gravity in engine?.engine.videoGravity = gravity }
        engine.applyCacheSize(cacheSizeForPolicy())
        engine.setSuperResolutionMode(superResolutionMode)
        engine.engine.bind(view: host.playerView)
        engine.onSnapshot = { [weak surface] snapshot in
            surface?.handle(snapshot: snapshot)
        }
        engine.onLog = { message in
            KazumiLogBuffer.player("aether: \(message)")
        }
        engine.onFirstFrame = { [weak surface] in
            surface?.hasFirstFrame = true
        }
        surface.onRecoverFromStall = { [weak engine, weak surface] time in
            guard let surface, surface.wantsPlaying, let engine else { return false }
            guard engine.recoverFromStall(at: time) else { return false }
            surface.prepareForPlaybackRestart()
            return true
        }
        // 全屏转场钉 drawable 是 mpv/MoltenVK 专有机制，Aether 图层随视图动画
        // resize，这两个钩子留空即可。
        surface.onBeginPinnedTransition = { _ in }
        surface.onCancelFullscreenTransition = { }

        context.coordinator.engine = engine
        context.coordinator.surface = surface
        context.coordinator.overlay = host.overlay
        context.coordinator.subtitleLabel = host.subtitleLabel
        context.coordinator.observeSubtitles(engine: engine.engine)
        surface.attach(engine: engine)
        surface.danmakuOverlay = host.overlay
        host.overlay.clock = surface
        host.updateVideoLayout(
            videoSize: surface.videoSize,
            fillMode: fillMode,
            danmakuTopInset: danmakuTopInset
        )
        host.updatePointerHidden(hidesPointer)
        context.coordinator.apply(
            url: url,
            referer: referer,
            userAgent: userAgent,
            cookie: cookie,
            superResolutionMode: superResolutionMode,
            proxyURL: proxyURL
        )
        return host
    }

    func updateUIView(_ uiView: AetherHostView, context: Context) {
        context.coordinator.surface = surface
        surface.attach(engine: context.coordinator.engine)
        context.coordinator.engine?.applyCacheSize(cacheSizeForPolicy())
        uiView.updateVideoLayout(
            videoSize: surface.videoSize,
            fillMode: fillMode,
            danmakuTopInset: danmakuTopInset
        )
        uiView.updatePointerHidden(hidesPointer)
        context.coordinator.apply(
            url: url,
            referer: referer,
            userAgent: userAgent,
            cookie: cookie,
            superResolutionMode: superResolutionMode,
            proxyURL: proxyURL
        )
        context.coordinator.overlay?.apply(
            comments: danmaku,
            style: danmakuStyle,
            playbackRate: danmakuPlaybackRate
        )
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    static func dismantleUIView(_ uiView: AetherHostView, coordinator: Coordinator) {
        coordinator.overlay?.clock = nil
        coordinator.overlay = nil
        uiView.overlay.clock = nil
        coordinator.subtitleCancellable?.cancel()
        coordinator.subtitleCancellable = nil
        coordinator.surface?.attach(engine: nil)
        coordinator.engine?.stop()
        coordinator.engine = nil
    }

    @MainActor
    final class Coordinator {
        weak var surface: PlayerSurfaceModel?
        weak var overlay: DanmakuOverlayView?
        weak var subtitleLabel: UILabel?
        var engine: AetherPlayerEngine?
        var subtitleCancellable: AnyCancellable?

        private var lastRequest: PlaybackRequest?
        private var lastLoadedURL: URL?
        private var lastProxy: String?

        func observeSubtitles(engine: AetherEngine) {
            // 内嵌字幕 overlay：文本/richText 画底部，位图字幕暂不画（见缺口清单）。
            subtitleCancellable = engine.$subtitleCues
                .combineLatest(engine.clock.$sourceTime)
                .sink { [weak self] cues, sourceTime in
                    guard let self, let label = subtitleLabel else { return }
                    let active = cues.filter {
                        $0.startTime <= sourceTime && sourceTime < $0.endTime
                    }
                    let text = active.compactMap { cue -> String? in
                        switch cue.body {
                        case .text(let value):
                            return value
                        case .richText(let runs):
                            return runs.map(\.text).joined()
                        case .image:
                            return nil
                        }
                    }.joined(separator: "\n")
                    if label.text != text {
                        label.text = text.isEmpty ? nil : text
                    }
                }
        }

        func apply(
            url: URL,
            referer: String?,
            userAgent: String?,
            cookie: String?,
            superResolutionMode: SuperResolutionMode,
            proxyURL: String?
        ) {
            guard let engine else { return }
            engine.setSuperResolutionMode(superResolutionMode)
            if proxyURL != lastProxy {
                lastProxy = proxyURL
                Self.applyProxy(proxyURL)
            }
            let request = PlaybackRequest(
                url: url,
                referer: referer,
                userAgent: userAgent,
                cookie: cookie
            )
            switch request.change(from: lastRequest) {
            case .unchanged:
                return
            case .headersOnly:
                guard lastLoadedURL == url, engine.hasLoadedSource else {
                    lastRequest = request
                    lastLoadedURL = url
                    surface?.markWantsPlaying()
                    engine.load(request)
                    return
                }
                lastRequest = request
                engine.updatePlaybackRequest(request)
                KazumiLogBuffer.player("播放请求头已刷新（同一地址，不重开）")
            case .urlChanged:
                lastRequest = request
                lastLoadedURL = url
                surface?.markWantsPlaying()
                engine.load(request)
            }
        }

        private static func applyProxy(_ proxyURL: String?) {
            guard let proxyURL, let url = URL(string: proxyURL),
                  let host = url.host, let port = url.port,
                  let endpointPort = NWEndpoint.Port(rawValue: UInt16(clamping: port))
            else {
                EngineNetwork.proxyConfigurations = []
                return
            }
            let endpoint = NWEndpoint.hostPort(
                host: NWEndpoint.Host(host),
                port: endpointPort
            )
            if url.scheme?.lowercased().hasPrefix("socks") == true {
                EngineNetwork.proxyConfigurations = [
                    ProxyConfiguration(socksv5Proxy: endpoint)
                ]
            } else {
                EngineNetwork.proxyConfigurations = [
                    ProxyConfiguration(httpCONNECTProxy: endpoint, tlsOptions: nil)
                ]
            }
        }
    }
}

extension AetherPlayerContainer.FillMode {
    /// 画面在容器里的可见矩形（fit / crop / stretch）。
    func videoRect(in bounds: CGRect, videoSize: CGSize) -> CGRect {
        guard videoSize.width > 0, videoSize.height > 0,
              bounds.width > 0, bounds.height > 0
        else { return bounds }

        let scaleX = bounds.width / videoSize.width
        let scaleY = bounds.height / videoSize.height
        let scale: CGFloat
        switch self {
        case .stretch:
            return bounds
        case .fit:
            scale = min(scaleX, scaleY)
        case .crop:
            scale = max(scaleX, scaleY)
        }
        let size = CGSize(width: videoSize.width * scale, height: videoSize.height * scale)
        let rect = CGRect(
            x: bounds.midX - size.width / 2,
            y: bounds.midY - size.height / 2,
            width: size.width,
            height: size.height
        )
        let visible = rect.intersection(bounds)
        return visible.isNull || visible.isEmpty ? bounds : visible
    }
}

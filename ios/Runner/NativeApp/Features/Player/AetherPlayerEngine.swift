//
//  AetherPlayerEngine.swift
//  Kazumi
//
//  AetherEngine 桥接层：把引擎的 Combine 状态翻译成播放页一直用的
//  250ms 快照（PlaybackSnapshot），界面与 PlayerSurfaceModel 状态机不动。
//

import AetherEngine
import Combine
import Foundation
import UIKit

/// 弹幕时钟等只读播放状态的提供者。
@MainActor
protocol PlayerClockProvider: AnyObject {
    var currentPlaybackTime: Double { get }
    var isPlayingNow: Bool { get }
    var isStalledNow: Bool { get }
    var hasStartedPlayback: Bool { get }
}

/// 当前文件的编码规格（「播放信息」页用）。拿不到的项留 nil，页面写「—」。
struct PlaybackInfo: Sendable, Equatable {
    var videoCodec: String? = nil
    var resolution: String? = nil
    var frameRate: String? = nil
    var videoBitrate: String? = nil
    var audioCodec: String? = nil
    var audioChannels: String? = nil
    var sampleRate: String? = nil
    var container: String? = nil
}

/// 一次加载走到哪一步。由引擎状态推，不由计时器推。
enum PlayerLoadPhase: Sendable {
    case idle
    case opening
    case awaitingFirstFrame
    case playing
}

/// 一次播放请求：地址与随请求一起送出的头。
struct PlaybackRequest: Equatable {
    let url: URL
    let referer: String?
    let userAgent: String?
    let cookie: String?

    enum Change: Equatable {
        case unchanged
        case headersOnly
        case urlChanged
    }

    func change(from previous: PlaybackRequest?) -> Change {
        guard let previous else { return .urlChanged }
        if previous == self { return .unchanged }
        if previous.url == url { return .headersOnly }
        return .urlChanged
    }
}

/// 引擎推给界面的一帧状态。
struct PlaybackSnapshot: Sendable {
    var time: Double
    var duration: Double
    var isPaused: Bool
    var isIdle: Bool
    var hasVideo: Bool
    var ended: Bool
    var loadError: String?
    var videoWidth: Double = 0
    var videoHeight: Double = 0
    var downloadSpeed: Double = 0
    var isSeeking: Bool = false
    var loadID: UInt64 = 0
    var freshVideoParams: Bool = false
    var loadPhase: PlayerLoadPhase = .idle
}

@MainActor
final class AetherPlayerEngine {
    /// 裸 AetherEngine，容器绑定视图、PiP 取图层、字幕 overlay 订阅都用它。
    let engine: AetherEngine

    var onSnapshot: ((PlaybackSnapshot) -> Void)?
    var onFirstFrame: (() -> Void)?
    var onLog: ((String) -> Void)?

    /// 宿主视图弱引用：playerScene 从这里取。
    weak var hostView: UIView?
    var playerScene: UIWindowScene? { hostView?.window?.windowScene }

    private var cancellables: Set<AnyCancellable> = []
    private var loadTask: Task<Void, Never>?
    private var loadID: UInt64 = 0
    private var currentRequest: PlaybackRequest?
    private var superResolutionMode: SuperResolutionMode = .off
    private var cacheByteBudget: Int?
    private var desiredRate: Float = 1
    private var muted = false
    private var volumeBeforeMute: Float = 1
    private var firstFrameReported = false
    private var stopped = false

    var hasLoadedSource: Bool { currentRequest != nil && !stopped }
    var isLocalFile: Bool { currentRequest?.url.isFileURL == true }
    var playableTime: Double { engine.bufferedPosition }

    init() throws {
        engine = try AetherEngine()
        // 裸图层宿主（无 AVPlayerViewController）：native 路线要引擎自己激活音频会话。
        engine.nativeAudioSessionActivationEnabled = true
        // Now Playing / 远程命令仍由宿主 NowPlayingCenter 负责，不开 owns* 开关。
        engine.maximumSubtitleOffsetSeconds = 0
        observeEngine()
    }

    private func observeEngine() {
        // 状态变化即时推一拍；时钟 tick 太密（10Hz），快照节拍仍由 250ms 定时器兜底，
        // 与界面防抖/断流自愈的拍数假设一致。
        engine.$state
            .sink { [weak self] _ in self?.emitSnapshot() }
            .store(in: &cancellables)
        engine.$playbackPhase
            .sink { [weak self] _ in self?.emitSnapshot() }
            .store(in: &cancellables)
        engine.$hasFirstFrameReadyForDisplay
            .sink { [weak self] ready in
                guard let self else { return }
                if ready, !self.firstFrameReported {
                    self.firstFrameReported = true
                    self.onFirstFrame?()
                }
                self.emitSnapshot()
            }
            .store(in: &cancellables)
        engine.$duration
            .sink { [weak self] _ in self?.emitSnapshot() }
            .store(in: &cancellables)
        Timer.publish(every: 0.25, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in self?.emitSnapshot() }
            .store(in: &cancellables)
    }

    private func emitSnapshot() {
        guard !stopped else { return }
        let state = engine.state
        let phase = engine.playbackPhase
        let isPaused: Bool
        switch phase {
        case .paused: isPaused = true
        default: isPaused = state == .paused
        }
        let isIdle: Bool
        switch phase {
        case .rebuffering, .stalled: isIdle = true
        default: isIdle = false
        }
        let loadPhase: PlayerLoadPhase
        switch state {
        case .idle:
            loadPhase = .idle
        case .loading:
            loadPhase = engine.isSessionReady ? .awaitingFirstFrame : .opening
        case .playing, .paused, .seeking, .ended, .error:
            loadPhase = engine.hasFirstFrameReadyForDisplay ? .playing : .awaitingFirstFrame
        }
        var loadError: String?
        if case .error(let message) = state {
            loadError = message
        }
        let width = Double(engine.sourceVideoWidth) * engine.sourceVideoPixelAspectRatio
        onSnapshot?(PlaybackSnapshot(
            time: engine.currentTime,
            duration: engine.duration,
            isPaused: isPaused,
            isIdle: isIdle,
            hasVideo: engine.sourceVideoWidth > 0,
            ended: state == .ended,
            loadError: loadError,
            videoWidth: width,
            videoHeight: Double(engine.sourceVideoHeight),
            downloadSpeed: 0,
            isSeeking: engine.isSeeking,
            loadID: loadID,
            freshVideoParams: engine.hasFirstFrameReadyForDisplay,
            loadPhase: loadPhase
        ))
    }

    // MARK: - 加载

    func load(_ request: PlaybackRequest) {
        currentRequest = request
        beginLoad(request, startPosition: nil)
    }

    /// 同一地址只换了请求头：更新引擎当前会话的头，不重开。
    func updatePlaybackRequest(_ request: PlaybackRequest) {
        currentRequest = request
        _ = engine.updateRequestHeaders(Self.headers(for: request))
    }

    /// 断流原位重连：同源重开并回到停住的位置。
    func recoverFromStall(at time: Double) -> Bool {
        guard let request = currentRequest, !request.url.isFileURL else { return false }
        beginLoad(request, startPosition: time)
        return true
    }

    private func beginLoad(_ request: PlaybackRequest, startPosition: Double?) {
        loadID &+= 1
        firstFrameReported = false
        let options = makeLoadOptions(for: request)
        loadTask?.cancel()
        emitSnapshot()
        loadTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                _ = try await engine.load(
                    url: request.url,
                    startPosition: startPosition,
                    options: options
                )
                if desiredRate != 1 {
                    engine.setRate(desiredRate)
                }
            } catch is CancellationError {
                // 被更新的 load/stop 取代，不是播放失败。
            } catch {
                // 失败同时经 state .error 推给界面，这里只记日志。
                onLog?("load 失败：\(error.localizedDescription)")
            }
            emitSnapshot()
        }
    }

    private static func headers(for request: PlaybackRequest) -> [String: String] {
        var headers: [String: String] = [:]
        if let referer = request.referer, !referer.isEmpty {
            headers["Referer"] = referer
        }
        if let userAgent = request.userAgent, !userAgent.isEmpty {
            headers["User-Agent"] = userAgent
        }
        if let cookie = request.cookie, !cookie.isEmpty {
            headers["Cookie"] = cookie
        }
        return headers
    }

    private func makeLoadOptions(for request: PlaybackRequest) -> LoadOptions {
        var options = LoadOptions()
        options.httpHeaders = Self.headers(for: request)
        options.autoplay = true
        // 内嵌字幕：中文优先，overlay 自绘 + native rendition 保 PiP/AirPlay。
        options.preferredSubtitleLanguages = ["zh-Hans", "zh-Hant", "zh"]
        options.prepareNativeSubtitles = true
        if let cacheByteBudget {
            options.sessionCacheByteBudget = cacheByteBudget
        }
        applySuperResolution(to: &options)
        return options
    }

    private static func lineArtSettings(for mode: SuperResolutionMode) -> LineArtSettings? {
        switch mode {
        case .off: nil
        case .restoreS: LineArtSettings(mode: .restore, size: .small)
        case .restoreM: LineArtSettings(mode: .restore, size: .medium)
        case .restoreL: LineArtSettings(mode: .restore, size: .large)
        case .restoreSoftM: LineArtSettings(mode: .restoreSoft, size: .medium)
        case .denoiseM: LineArtSettings(mode: .denoise, size: .medium)
        case .upscaleOnlyM: LineArtSettings(mode: .upscaleOnly, size: .medium)
        }
    }

    private func applySuperResolution(to options: inout LoadOptions) {
        let lineArt = Self.lineArtSettings(for: superResolutionMode)
        options.upscalesLowResolutionVideo = lineArt != nil
        options.upscalesFullHDVideo = lineArt != nil
        if let lineArt {
            options.upscaleScaler = .lineArt
            options.lineArt = lineArt
        }
    }

    /// 超分档位变化：已加载时先试原地热切换（AE#1317 setLineArt），
    /// 没有线稿阶段在跑（返回 false）再经 reloadAtCurrentPosition 修正，不重开地址。
    func setSuperResolutionMode(_ mode: SuperResolutionMode) {
        guard mode != superResolutionMode else { return }
        let previous = superResolutionMode
        superResolutionMode = mode
        guard hasLoadedSource else { return }
        if Self.lineArtSettings(for: previous) != nil,
           let settings = Self.lineArtSettings(for: mode),
           engine.setLineArt(settings) {
            onLog?("超分档位热切换：\(mode.title)")
            emitSnapshot()
            return
        }
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                _ = try await engine.reloadAtCurrentPosition { options in
                    self.applySuperResolution(to: &options)
                }
            } catch is CancellationError {
            } catch {
                onLog?("超分档位修正失败：\(error.localizedDescription)")
            }
            emitSnapshot()
        }
    }

    func applyCacheSize(_ bytes: Int) {
        cacheByteBudget = bytes
    }

    // MARK: - 传输控制

    func play() { engine.play() }
    func pause() { engine.pause() }

    func seek(to time: Double) {
        Task { @MainActor [engine] in
            await engine.seek(to: time, exact: true)
        }
    }

    func setSpeed(_ rate: Float) {
        desiredRate = rate
        engine.setRate(rate)
    }

    func setVolume(_ normalized: Double) {
        let value = Float(min(max(normalized, 0), 1))
        if !muted {
            engine.volume = value
        }
        volumeBeforeMute = value
    }

    func setMuted(_ muted: Bool) {
        self.muted = muted
        engine.volume = muted ? 0 : volumeBeforeMute
    }

    /// 后台/PiP 渲染锁：Aether 自己管管线保活，这里只记状态给 PiP 协调。
    func setRenderingLocked(_ locked: Bool) {
        engine.retainsVideoPipelineWhenBackgrounded = locked
    }

    func stop() {
        guard !stopped else { return }
        stopped = true
        loadTask?.cancel()
        loadTask = nil
        cancellables.removeAll()
        engine.stop(resetDisplayCriteria: false, finalTeardown: true)
        currentRequest = nil
    }

    // MARK: - 截屏 / 信息

    func captureFrameToFile() async -> (url: URL?, note: String) {
        let wasPlaying = engine.state == .playing
        if wasPlaying {
            engine.pause()
        }
        defer {
            if wasPlaying {
                engine.play()
            }
        }
        guard let frame = await engine.captureDisplayedFrame() else {
            return (nil, "截图失败：当前帧取不到")
        }
        let image = UIImage(cgImage: frame.image)
        guard let data = image.pngData() else {
            return (nil, "截图失败：图片编码失败")
        }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("kazumi-screenshot-\(UUID().uuidString).png")
        do {
            try data.write(to: url, options: .atomic)
            return (url, "截图已保存")
        } catch {
            return (nil, "截图失败：\(error.localizedDescription)")
        }
    }

    func playbackInfo() -> PlaybackInfo {
        var info = PlaybackInfo()
        info.videoCodec = engine.sourceVideoCodecName
        if engine.sourceVideoWidth > 0, engine.sourceVideoHeight > 0 {
            info.resolution = "\(engine.sourceVideoWidth)×\(engine.sourceVideoHeight)"
        }
        if let fps = engine.sourceVideoFrameRate, fps > 0 {
            info.frameRate = String(format: "%.3f fps", fps)
        }
        if engine.sourceVideoBitrate > 0 {
            info.videoBitrate = String(
                format: "%.2f Mbps",
                Double(engine.sourceVideoBitrate) / 1_000_000
            )
        }
        if let track = engine.audioTracks.first(where: { $0.id == engine.activeAudioTrackIndex })
            ?? engine.audioTracks.first {
            info.audioCodec = track.codec
            if track.channels > 0 {
                info.audioChannels = "\(track.channels)"
            }
            if track.sampleRate > 0 {
                info.sampleRate = "\(track.sampleRate) Hz"
            }
        }
        info.container = engine.sourceContainerFormat
        return info
    }

    /// 超分实际跑的档位（可能被帧预算降档），播放信息页显示。
    func upscaleStatusDescription() -> String {
        guard superResolutionMode != .off else { return "关" }
        guard let status = engine.activeUpscale else { return "未生效" }
        if let reason = status.disabledReason {
            return "已关闭（\(reason)）"
        }
        if let lineArt = status.lineArt {
            let mode: String
            switch lineArt.mode {
            case .restore: mode = String(localized: "修复")
            case .restoreSoft: mode = String(localized: "柔和修复")
            case .denoise: mode = String(localized: "去噪")
            case .upscaleOnly: mode = String(localized: "仅放大")
            }
            let size: String
            switch lineArt.size {
            case .small: size = String(localized: "小")
            case .medium: size = String(localized: "中")
            case .large: size = String(localized: "大")
            }
            return "\(mode)·\(size)\(status.degraded ? "（已降档）" : "")"
        }
        return "\(status.scaler)"
    }
}

//
//  PlayerSheets.swift
//  Kazumi
//
//  从 PlayerScreen.swift 抽出：投屏、外部播放与播放信息三张小 sheet。
//  PlayerScreen 只传 surface、菜单状态、媒体地址与方向结果；
//  sheet 内的版面、文案、复制提示与关闭行为一行未改。
//

import SwiftUI
import UIKit

struct PlayerCastSheetView: View {
    var surface: PlayerSurfaceModel
    var mediaURL: String?

    /// 远程投屏：AirPlay / DLNA 二选一，版面见 `CastSheet`（design-cast.md）。
    var body: some View {
        CastSheet(
            mediaURL: mediaURL,
            onPlay: { surface.play() },
            onPause: { surface.pause() },
            onSeek: { surface.seek(to: $0) },
            position: surface.currentTime,
            duration: surface.duration
        )
    }
}

struct PlayerExternalPlaySheet: View {
    var mediaURL: String?

    /// 外部播放：把这一集的地址交给系统分享面板，装了 VLC、Infuse 这类播放器就能在那里打开。
    @ViewBuilder
    var body: some View {
        if let urlString = mediaURL, let url = URL(string: urlString) {
            ShareSheet(items: [url])
                .presentationDetents([.medium, .large])
        } else {
            ContentUnavailableView("还没有解析出地址", systemImage: "play.slash")
                .presentationDetents([.height(200)])
        }
    }
}

struct PlayerVideoInfoSheet: View {
    var surface: PlayerSurfaceModel
    var menu: PlayerMenuModel
    var mediaURL: String?
    var superResolutionTitle: String
    var lastOrientationResult: String

    @Environment(\.colorScheme) private var colorScheme

    /// 播放信息：这一集文件的实际编码规格 + 媒体地址，只读。
    /// 值从 mpv 现读，拿不到的项写「—」；深浅色跟着主题走。
    var body: some View {
        let info = surface.playbackInfo()
        let mediaURL = mediaURL
        let rows: [(title: String, value: String)] = [
            (String(localized: "视频编码"), info?.videoCodec ?? "—"),
            (String(localized: "分辨率"), info?.resolution ?? "—"),
            (String(localized: "帧率"), info?.frameRate ?? "—"),
            (String(localized: "码率"), info?.videoBitrate ?? "—"),
            (String(localized: "音频编码"), info?.audioCodec ?? "—"),
            (String(localized: "声道"), info?.audioChannels ?? "—"),
            (String(localized: "采样率"), info?.sampleRate ?? "—"),
            (String(localized: "容器"), info?.container ?? "—"),
            (String(localized: "方向"), orientationSummary),
            // 超分到底有没有喂进 mpv：这里显示真正找到的着色器文件数
            // （Colo 2026-10-28：是 0 就是没挂上，是 6 但画面没变才是着色器本身的问题）。
            ("超分辨率", String(localized: "\(String(describing: superResolutionTitle)) · \(String(describing: surface.appliedShaderCount())) 颗着色器（已挂）")),
        ]
        return NavigationStack {
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(rows.indices, id: \.self) { index in
                        if index > 0 {
                            Divider()
                                .padding(.leading, 16)
                        }
                        infoRow(rows[index])
                    }
                    Divider()
                        .padding(.leading, 16)
                    mediaURLRow(mediaURL)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 20)
            }
            .background(KazumiPalette.groupedBackground(for: colorScheme).ignoresSafeArea())
            .navigationTitle("播放信息")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        menu.activeSheet = nil
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 17, weight: .regular))
                            .foregroundStyle(Color.primary)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("关闭")
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onDisappear {
            // 关掉时把「已复制」与定时器收干净，下次打开不带着上一次的状态。
            menu.mediaURLCopiedTask?.cancel()
            menu.mediaURLCopied = false
        }
        .presentationDetents([.medium, .large])
    }

    /// 「方向」那一行的值：支持哪些、现在是哪个、上次请求什么结果。
    /// 横屏切不回横屏时，一眼就能分出是系统没给还是我们没请求（Colo 2026-10-28）。
    private var orientationSummary: String {
        let supported = OrientationLock.mask
        var names: [String] = []
        if supported.contains(.portrait) { names.append(String(localized: "竖")) }
        if supported.contains(.landscapeLeft) { names.append(String(localized: "横左")) }
        if supported.contains(.landscapeRight) { names.append(String(localized: "横右")) }
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
        let current: String
        switch scene?.effectiveGeometry.interfaceOrientation {
        case .landscapeLeft: current = "横左"
        case .landscapeRight: current = "横右"
        case .portrait, .portraitUpsideDown: current = "竖"
        default: current = "—"
        }
        let nameList = names.joined(separator: "+")
        return String(localized: "支持 \(nameList) · 当前 \(current) · \(lastOrientationResult)")
    }

    /// 播放信息里的一条：左标题、右值。
    private func infoRow(_ row: (title: String, value: String)) -> some View {
        HStack(spacing: 16) {
            Text(row.title)
                .font(.footnote)
                .foregroundStyle(KazumiPalette.secondaryText(for: colorScheme))
            Spacer(minLength: 12)
            Text(row.value)
                .font(.system(size: 15).monospacedDigit())
                .multilineTextAlignment(.trailing)
        }
        .frame(minHeight: 44)
        .padding(.horizontal, 16)
        .accessibilityElement(children: .combine)
    }

    /// 媒体地址：点一下复制完整地址；复制后右侧闪一下「已复制」并震一下。
    /// 屏上只显示一行、中间截断，长地址不会把排版撑破。
    private func mediaURLRow(_ urlString: String?) -> some View {
        Button {
            guard let urlString else { return }
            UIPasteboard.general.string = urlString
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            menu.mediaURLCopied = true
            menu.mediaURLCopiedTask?.cancel()
            menu.mediaURLCopiedTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(1200))
                guard !Task.isCancelled else { return }
                menu.mediaURLCopied = false
            }
        } label: {
            HStack(spacing: 16) {
                Text("媒体地址")
                    .font(.footnote)
                    .foregroundStyle(KazumiPalette.secondaryText(for: colorScheme))
                Spacer(minLength: 12)
                Text(menu.mediaURLCopied ? "已复制" : (urlString ?? "—"))
                    .font(.system(size: 15).monospacedDigit())
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .multilineTextAlignment(.trailing)
                    .foregroundStyle(
                        menu.mediaURLCopied
                            ? KazumiPalette.accent(for: colorScheme)
                            : Color.primary
                    )
            }
            .frame(minHeight: 44)
            .padding(.horizontal, 16)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(urlString == nil)
        .accessibilityLabel("媒体地址")
        .accessibilityValue(menu.mediaURLCopied ? "已复制" : (urlString ?? String(localized: "不可用")))
        .accessibilityHint("点按复制完整地址")
    }
}

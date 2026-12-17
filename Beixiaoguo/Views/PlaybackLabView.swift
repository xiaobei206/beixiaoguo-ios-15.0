import SwiftUI
import BeixiaoguoCore

struct PlaybackLabView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var player: PlayerManager
    @ObservedObject private var playbackLab: PlaybackLabStore
    @State private var draft = PlaybackLabConfig.preset(.balanced)
    private let gold = Color(red: 0.88, green: 0.73, blue: 0.43)
    private let panel = Color(red: 0.12, green: 0.12, blue: 0.12)

    init(player: PlayerManager, playbackLab: PlaybackLabStore) {
        _player = ObservedObject(wrappedValue: player)
        _playbackLab = ObservedObject(wrappedValue: playbackLab)
    }

    private var activeConfig: PlaybackLabConfig { playbackLab.config }
    private var hasUnappliedChanges: Bool { draft != activeConfig }
    private var isIOS15ExperimentSystem: Bool {
        ProcessInfo.processInfo.operatingSystemVersion.majorVersion == 15
    }

    private var currentCacheDescription: String {
        guard activeConfig.mediaPrefetchEnabled else { return "正文预取已关闭" }
        if player.currentStreamIsHLS == true {
            return "HLS 分片正文尚未预取（目前仅准备播放资源）"
        }
        if let progress = player.activeCacheProgress { return Self.cacheText(progress) }
        if player.currentStreamIsHLS == nil { return "未在播放（退出播放器后自动释放 RAM）" }
        return "MP4 正文缓存尚未启动"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                hero
                VStack(alignment: .leading, spacing: 12) {
                    Text("性能方案").font(.headline).foregroundColor(gold)
                    HStack(spacing: 9) { presetCard(.balanced); presetCard(.optimized); presetCard(.performance) }
                    Text(draft.profile.summary).font(.caption).foregroundColor(.white.opacity(0.62))
                }
                .padding(15).background(panel, in: RoundedRectangle(cornerRadius: 17))

                VStack(alignment: .leading, spacing: 13) {
                    Text("连播切集引擎").font(.headline).foregroundColor(gold)
                    Picker("切集引擎", selection: Binding(
                        get: { draft.transitionMode },
                        set: { nextMode in
                            draft.transitionMode = nextMode
                            draft.suppressControlsOnAutoNext = nextMode != .classic
                            draft.profile = .custom
                        }
                    )) {
                        Text("经典").tag(EpisodeTransitionMode.classic)
                        Text("方案 A · 队列").tag(EpisodeTransitionMode.queue)
                        Text("方案 B · 双核").tag(EpisodeTransitionMode.dualRelay)
                    }
                    .pickerStyle(SegmentedPickerStyle())
                    .tint(gold)
                    Text(draft.transitionMode.summary)
                        .font(.caption2).foregroundColor(.white.opacity(0.60))
                        .fixedSize(horizontal: false, vertical: true)
                    if draft.transitionMode == .queue {
                        valueSlider("提前预排时机（0=立即）", value: Binding(
                            get: { Double(draft.queueLeadSeconds) },
                            set: { draft.queueLeadSeconds = Int($0); draft.profile = .custom }
                        ), range: 0...120, suffix: " 秒")
                    } else if draft.transitionMode == .dualRelay {
                        valueSlider("副核热启提前量", value: Binding(
                            get: { Double(draft.relayLeadSeconds) },
                            set: { draft.relayLeadSeconds = Int($0); draft.profile = .custom }
                        ), range: 3...60, suffix: " 秒")
                        Toggle("提前预渲染首帧（PiP/后台自动关闭）", isOn: Binding(
                            get: { draft.relayPrerenderFirstFrame },
                            set: { draft.relayPrerenderFirstFrame = $0; draft.profile = .custom }
                        )).tint(gold).foregroundColor(.white)
                        valueSlider("交接提前量", value: Binding(
                            get: { Double(draft.relayHandoffLeadMs) },
                            set: { draft.relayHandoffLeadMs = (Int($0) / 10) * 10; draft.profile = .custom }
                        ), range: 0...300, step: 10, suffix: " ms")
                    }
                    Toggle("允许连续衔接到下一季", isOn: Binding(
                        get: { draft.queueCrossSeason },
                        set: { draft.queueCrossSeason = $0; draft.profile = .custom }
                    )).tint(gold).foregroundColor(.white)
                    Toggle("自动连播不弹出控制栏", isOn: Binding(
                        get: { draft.suppressControlsOnAutoNext },
                        set: { draft.suppressControlsOnAutoNext = $0; draft.profile = .custom }
                    )).tint(gold).foregroundColor(.white)
                    Text("方案 B 仅在前台自研 MP4 播放且非 PiP 时使用备用解码器；其他情况自动降级方案 A。收到内存警告会立即释放副核。")
                        .font(.caption2).foregroundColor(.white.opacity(0.55))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(15).background(panel, in: RoundedRectangle(cornerRadius: 17))

                VStack(alignment: .leading, spacing: 15) {
                    Text("Geek 参数").font(.headline).foregroundColor(gold)
                    Picker("播放引擎策略", selection: Binding(
                        get: { draft.enginePolicy },
                        set: { draft.enginePolicy = $0; draft.profile = .custom }
                    )) {
                        Text("自动（MP4 优先自研核）").tag(PlaybackEnginePolicy.automatic)
                        Text("仅使用 AVPlayer").tag(PlaybackEnginePolicy.avPlayerOnly)
                    }
                    .pickerStyle(SegmentedPickerStyle())
                    .tint(gold)
                    Text("自动模式会对经 StreamLoader 成功解密/规范化、且解析器与编码器均支持的 progressive MP4 优先启用自研解码与 SampleBuffer 渲染；HLS、未知容器和不支持的编码继续使用 AVPlayer。自研引擎可使用 SampleBuffer PiP；系统生命周期、音频路由或解码/渲染错误可能触发受控回退。播放实验室切换会作用于当前集。")
                        .font(.caption2).foregroundColor(.white.opacity(0.55)).fixedSize(horizontal: false, vertical: true)
                    Toggle("自动准备后续剧集资源", isOn: Binding(
                        get: { draft.prewarmEnabled },
                        set: { draft.prewarmEnabled = $0; draft.profile = .custom }
                    )).tint(gold).foregroundColor(.white)
                    Toggle("同时预下载视频正文到 RAM", isOn: Binding(
                        get: { draft.mediaPrefetchEnabled },
                        set: { draft.mediaPrefetchEnabled = $0; draft.profile = .custom }
                    )).tint(gold).foregroundColor(.white)
                    Text("关闭正文预取时仍会提前解析播放地址和 MP4/CENC 文件结构；不会持续下载媒体正文，也不会写入闪存。")
                        .font(.caption2).foregroundColor(.white.opacity(0.55)).fixedSize(horizontal: false, vertical: true)
                    valueSlider("稳定播放后等待预热", value: Binding(
                        get: { Double(draft.delaySeconds) },
                        set: { draft.delaySeconds = Int($0); draft.profile = .custom }
                    ), range: 0...20, suffix: " 秒")
                    Text("注意：此项越小，缓存越早开始；20 秒表示要多等 20 秒。容量想调大，调整下面的 RAM 缓存目标和单集预取上限。")
                        .font(.caption2).foregroundColor(.white.opacity(0.55)).fixedSize(horizontal: false, vertical: true)
                    valueSlider("保留已看集数", value: Binding(
                        get: { Double(draft.retainedPreviousDepth) },
                        set: { draft.retainedPreviousDepth = Int($0); draft.profile = .custom }
                    ), range: 0...3, suffix: " 集")
                    valueSlider("预热后续集数", value: Binding(
                        get: { Double(draft.resourceDepth) },
                        set: { draft.resourceDepth = Int($0); draft.profile = .custom }
                    ), range: 1...8, suffix: " 集")
                    valueSlider("RAM 缓存目标", value: Binding(
                        get: { Double(draft.ramLimitMiB) },
                        set: { draft.ramLimitMiB = Int($0); draft.profile = .custom }
                    ), range: 32...384, suffix: " MiB")
                    valueSlider("单集预取上限", value: Binding(
                        get: { Double(draft.prefetchLimitMiB) },
                        set: { draft.prefetchLimitMiB = Int($0); draft.profile = .custom }
                    ), range: 8...128, suffix: " MiB")
                }
                .padding(15).background(panel, in: RoundedRectangle(cornerRadius: 17))

                VStack(alignment: .leading, spacing: 11) {
                    Text("实时运行状态").font(.headline).foregroundColor(gold)
                    statusRow("当前方案", activeConfig.profile.title)
                    statusRow("播放引擎策略", activeConfig.enginePolicy == .automatic ? "自动（MP4 自研优先策略）" : "仅使用 AVPlayer")
                    statusRow("切集模式", activeConfig.transitionMode.title)
                    statusRow("切集运行状态", player.transitionStatus)
                    statusRow("上次切集启动耗时", player.lastSwitchLatencyMs.map { "\($0) ms" } ?? "尚未测得")
                    statusRow("参数应用状态", hasUnappliedChanges ? "有修改尚未应用" : "已应用")
                    statusRow("设备物理内存", "\(ProcessInfo.processInfo.physicalMemory / (1024 * 1024)) MiB")
                    statusRow("RAM 缓存预算", "\(activeConfig.ramLimitMiB) MiB")
                    statusRow("有效运行上限", "\(player.effectiveRamBudgetMiB) MiB")
                    statusRow("预热启动延迟", "\(activeConfig.delaySeconds) 秒")
                    statusRow("保留已看目标", "\(activeConfig.retainedPreviousDepth) 集")
                    statusRow("后续集数目标", "\(activeConfig.resourceDepth) 集")
                    statusRow("单集预取上限", "\(activeConfig.prefetchLimitMiB) MiB")
                    statusRow("后续资源预热", activeConfig.prewarmEnabled ? "已开启" : "已关闭")
                    statusRow("正文 RAM 预取", activeConfig.mediaPrefetchEnabled ? "已开启" : "已关闭")
                    statusRow("预热状态", player.prewarmStatus)
                    statusRow("当前集 RAM 正文", currentCacheDescription)
                    statusRow("累计 RAM 缓存", Self.bytes(player.prewarmedBytes))
                    statusRow("已看保留剧集", player.retainedEpisodes.isEmpty ? "暂无" : player.retainedEpisodes.map { "第\($0)集" }.joined(separator: "、"))
                    ForEach(player.retainedCacheProgress.keys.sorted(), id: \.self) { number in
                        if let progress = player.retainedCacheProgress[number] {
                            statusRow("已看第\(number)集 RAM", Self.cacheText(progress))
                        }
                    }
                    statusRow("已准备剧集", player.prewarmEpisodes.isEmpty ? "暂无" : player.prewarmEpisodes.map { "第\($0)集" }.joined(separator: "、"))
                    ForEach(player.prewarmCacheProgress.keys.sorted(), id: \.self) { number in
                        if let progress = player.prewarmCacheProgress[number] {
                            statusRow("第\(number)集 RAM 正文", Self.cacheText(progress))
                        }
                    }
                    statusRow("媒体正文闪存写入", "0 MiB · 不主动落盘")
                    Text("RAM 参数是应用自身缓存预算，不是向 iOS 预留内存。退出播放器会自动释放缓存；播放中可打开「更多 → 播放诊断信息」实时查看缓存窗口。")
                        .font(.caption2).foregroundColor(.white.opacity(0.55)).fixedSize(horizontal: false, vertical: true)
                }
                .padding(15).background(panel, in: RoundedRectangle(cornerRadius: 17))

                HStack(spacing: 12) {
                    Button {
                        selectPreset(.balanced, resetTransition: true, resetEnginePolicy: true)
                        model.applyPlaybackLab(draft)
                    } label: {
                        Text("恢复默认").font(.subheadline.weight(.semibold)).foregroundColor(gold)
                            .frame(maxWidth: .infinity).padding(.vertical, 13)
                            .overlay(RoundedRectangle(cornerRadius: 12).stroke(gold.opacity(0.5), lineWidth: 1))
                    }
                    Button { model.applyPlaybackLab(draft) } label: {
                        Text(hasUnappliedChanges ? "应用参数" : "参数已应用").font(.subheadline.weight(.bold)).foregroundColor(.black)
                            .frame(maxWidth: .infinity).padding(.vertical, 13)
                            .background(gold, in: RoundedRectangle(cornerRadius: 12))
                    }
                }

                VStack(alignment: .leading, spacing: 12) {
                    Text("3× 卡顿诊断实验").font(.headline).foregroundColor(gold)
                    Text("默认完全保持现有播放行为。实验选项不保存到长期设置，退出应用后自动恢复默认；不会为测帧间隔额外挂载 AVPlayerItemVideoOutput。")
                        .font(.caption2).foregroundColor(.white.opacity(0.58)).fixedSize(horizontal: false, vertical: true)
                    Picker("iOS 15 起播方式（新剧集生效）", selection: Binding(
                        get: { player.startupExperimentMode },
                        set: { player.setStartupExperimentMode($0) }
                    )) {
                        ForEach(PlaybackStartupExperiment.allCases) { mode in Text(mode.title).tag(mode) }
                    }
                    .pickerStyle(SegmentedPickerStyle())
                    .tint(gold)
                    .disabled(!isIOS15ExperimentSystem)
                    statusRow("起播实验状态", isIOS15ExperimentSystem
                        ? (player.startupExperimentMode == .playImmediately ? "默认路径" : "实验路径 · 下一集起效")
                        : "仅 iOS 15.x 生效；当前系统不变更")
                    Picker("音频变速算法（即时）", selection: Binding(
                        get: { player.audioPitchExperimentMode },
                        set: { player.setAudioPitchExperimentMode($0) }
                    )) {
                        ForEach(PlaybackAudioPitchExperiment.allCases) { mode in Text(mode.title).tag(mode) }
                    }
                    .pickerStyle(SegmentedPickerStyle())
                    .tint(gold)
                    .disabled(!isIOS15ExperimentSystem)
                    statusRow("音频算法实验", player.audioPitchExperimentMode.title)
                    Button {
                        player.setStartupExperimentMode(.playImmediately)
                        player.setAudioPitchExperimentMode(.systemDefault)
                    } label: {
                        Text("恢复实验默认（不影响缓存参数）")
                            .font(.caption.weight(.semibold))
                            .foregroundColor(gold)
                            .frame(maxWidth: .infinity).padding(.vertical, 9)
                            .overlay(RoundedRectangle(cornerRadius: 10).stroke(gold.opacity(0.4), lineWidth: 1))
                    }
                    Text("起播方式只在 iOS 15.x 新剧集启动时对照 playImmediately 与直接 rate 设速；音频算法切换即时作用于当前集。Range 访问模式是供数路径证据，不单凭它断言 I-frame-only 解码。")
                        .font(.caption2).foregroundColor(.white.opacity(0.58)).fixedSize(horizontal: false, vertical: true)
                }
                .padding(15).background(panel, in: RoundedRectangle(cornerRadius: 17))
            }
            .padding(15)
        }
        .background(Color.black.ignoresSafeArea())
        .navigationTitle("播放实验室").navigationBarTitleDisplayMode(.inline).preferredColorScheme(.dark)
        .onAppear { draft = playbackLab.config }
    }

    private var hero: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: "waveform.path.ecg").font(.system(size: 26)).foregroundColor(gold)
                Spacer()
                Text("PLAYBACK LAB").font(.system(size: 10, weight: .bold, design: .rounded))
                    .tracking(2.3).foregroundColor(gold.opacity(0.75))
            }
            Text("播放实验室").font(.title2.bold()).foregroundColor(.white)
            Text("针对短剧连续播放优化前后缓存窗口、内存与切集体验。")
                .font(.subheadline).foregroundColor(.white.opacity(0.62))
        }
        .padding(18).frame(maxWidth: .infinity, alignment: .leading)
        .background(LinearGradient(
            colors: [Color(red: 0.20, green: 0.17, blue: 0.12), Color(red: 0.08, green: 0.08, blue: 0.08)],
            startPoint: .topLeading, endPoint: .bottomTrailing
        ), in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(gold.opacity(0.24), lineWidth: 1))
    }

    private func selectPreset(
        _ preset: PlaybackLabPreset,
        resetTransition: Bool = false,
        resetEnginePolicy: Bool = false
    ) {
        let selectedEnginePolicy = draft.enginePolicy
        let previous = draft
        draft = PlaybackLabConfig.preset(preset)
        if !resetEnginePolicy {
            draft.enginePolicy = selectedEnginePolicy
        }
        if !resetTransition {
            draft.transitionMode = previous.transitionMode
            draft.queueLeadSeconds = previous.queueLeadSeconds
            draft.queueCrossSeason = previous.queueCrossSeason
            draft.relayLeadSeconds = previous.relayLeadSeconds
            draft.relayPrerenderFirstFrame = previous.relayPrerenderFirstFrame
            draft.relayHandoffLeadMs = previous.relayHandoffLeadMs
            draft.suppressControlsOnAutoNext = previous.suppressControlsOnAutoNext
        }
    }

    private func presetCard(_ preset: PlaybackLabPreset) -> some View {
        let config = PlaybackLabConfig.preset(preset)
        let selected = draft.profile == preset
        return Button { selectPreset(preset) } label: {
            VStack(spacing: 7) {
                Image(systemName: preset == .balanced ? "scale.3d" : (preset == .optimized ? "bolt.fill" : "speedometer"))
                    .font(.title3).foregroundColor(selected ? .black : gold)
                Text(preset.title).font(.caption.weight(.semibold)).foregroundColor(selected ? .black : .white).lineLimit(1)
                Text("\(config.ramLimitMiB) MiB").font(.caption2.monospacedDigit())
                    .foregroundColor(selected ? .black.opacity(0.65) : .white.opacity(0.55))
            }
            .frame(maxWidth: .infinity).padding(.vertical, 12)
            .background(selected ? gold : Color.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
    }

    private func valueSlider(
        _ title: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        step: Double = 1,
        suffix: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(title).font(.subheadline).foregroundColor(.white.opacity(0.86))
                Spacer()
                Text("\(Int(value.wrappedValue))\(suffix)").font(.caption.monospacedDigit().weight(.semibold)).foregroundColor(gold)
            }
            Slider(value: value, in: range, step: step).tint(gold)
        }
    }

    private func statusRow(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.caption).foregroundColor(.white.opacity(0.55))
            Spacer(minLength: 10)
            Text(value).font(.caption.weight(.medium)).foregroundColor(.white).multilineTextAlignment(.trailing)
        }
    }

    private static func cacheText(_ progress: StreamCacheProgress) -> String {
        let cached = Double(progress.cachedBytes) / 1_048_576
        let total = Double(progress.totalBytes) / 1_048_576
        return progress.isComplete
            ? String(format: "整集完成 · %.1f MiB", total)
            : String(format: "%.1f / %.1f MiB", cached, total)
    }

    private static func bytes(_ count: Int64) -> String {
        if count >= 1_048_576 { return String(format: "%.1f MiB", Double(count) / 1_048_576) }
        return "\(max(0, count) / 1024) KiB"
    }
}

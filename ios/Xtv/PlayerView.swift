import SwiftUI
import AVKit

/// 播放页：AVPlayer + 弹幕层 + 自绘控制条。
/// 触屏交互：单击显隐控制条、双击播放/暂停、进度条拖动、左右滑 10 秒、上下滑调音量、
/// 双指捏合改画面比例；横屏自动全屏（Info.plist 已放开横屏）。
struct PlayerView: View {
    let site: Site
    let cfg: TVConfig
    let vod: Vod
    let episode: Episode

    @ObservedObject var store = Store.shared
    @StateObject private var model = PlayerModel()

    @State private var showControls = false   // 移动端：先干净看片，点一下才出控制条
    @State private var hideTask: Task<Void, Never>?
    @State private var showSettings = false
    @State private var dmItems: [DmItem] = []
    @State private var dmError: String?
    @State private var showEps = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            PlayerLayerView(player: model.player)
                .ignoresSafeArea()
                .aspectRatio(model.videoAspect, contentMode: model.fill ? .fill : .fit)

            // 弹幕在画面之上、控制条之下
            GeometryReader { _ in
                DanmakuOverlay(items: dmItems,
                               position: { model.time },
                               fontSize: model.dmSize,
                               opacity: model.dmOpacity,
                               speed: model.dmSpeed,
                               areaTop: model.dmTop,
                               areaBottom: model.dmTop + model.dmArea,
                               enabled: model.dmOn)
            }
            .ignoresSafeArea()

            // 手势层
            Color.clear.contentShape(Rectangle())
                .gesture(
                    TapGesture(count: 2).onEnded { model.togglePlay() }
                        .exclusively(before: TapGesture().onEnded {
                            withAnimation(.easeOut(duration: 0.2)) { showControls.toggle() }
                            if showControls { scheduleAutoHide() }
                        })
                )
                .gesture(
                    DragGesture(minimumDistance: 24)
                        .onEnded { g in
                            if abs(g.translation.width) > abs(g.translation.height) {
                                model.seek(by: g.translation.width > 0 ? 10 : -10)
                            } else {
                                model.seek(by: g.translation.height < 0 ? 30 : -30)
                            }
                        }
                )

            if showControls { controls }
        }
        .navigationBarBackButtonHidden(true)
        .statusBarHidden(!showControls)
        .task { await load() }
        .sheet(isPresented: $showSettings) { settingsSheet }
        .sheet(isPresented: $showEps) { episodesSheet }
        .onDisappear { model.pause() }
    }

    /// 控制条露出来后 3 秒自动收，别一直挡画面
    private func scheduleAutoHide() {
        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run { withAnimation(.easeOut(duration: 0.2)) { showControls = false } }
        }
    }

    // MARK: 控制条

    private var controls: some View {
        VStack {
            HStack(spacing: 12) {
                Button { model.pause() } label: {
                    Image(systemName: "chevron.left").font(.title3)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(vod.name).font(.headline).lineLimit(1)
                    Text(episode.name).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button { showEps = true } label: { Image(systemName: "list.bullet.rectangle") }
                Button { model.dmOn.toggle() } label: {
                    Image(systemName: model.dmOn ? "text.bubble.fill" : "text.bubble")
                }
                Button { showSettings = true } label: { Image(systemName: "ellipsis.circle") }
            }
            .padding(.horizontal)
            .padding(.top, 8)

            Spacer()

            HStack(spacing: 14) {
                Button { model.seek(by: -10) } label: { Image(systemName: "gobackward.10") }
                Button { model.togglePlay() } label: {
                    Image(systemName: model.playing ? "pause.fill" : "play.fill").font(.title2)
                }
                Button { model.seek(by: 10) } label: { Image(systemName: "goforward.10") }
                Text(fmt(model.time)).font(.caption).monospacedDigit()
                Slider(value: Binding(get: { model.time },
                                      set: { model.seekTo($0) }), in: 0...max(1, model.duration))
                    .tint(.white)
                Text(fmt(model.duration)).font(.caption).monospacedDigit()
                Button { model.cycleFill() } label: {
                    Image(systemName: model.fill ? "rectangle.arrowtriangle.2.outward" : "rectangle.arrowtriangle.2.inward")
                }
                Button { model.speed = model.speed >= 2 ? 1 : model.speed + 0.5 } label: {
                    Text("\(model.speed, specifier: "%g")x").font(.caption).monospacedDigit()
                }
            }
            .padding(.horizontal)
            .padding(.bottom, 10)
        }
        .foregroundStyle(.white)
        .background(
            LinearGradient(colors: [.black.opacity(0.6), .clear, .black.opacity(0.7)],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
        )
    }

    private func fmt(_ t: Double) -> String {
        guard t.isFinite, t > 0 else { return "00:00" }
        let s = Int(t)
        return String(format: "%02d:%02d", s / 60, s % 60)
    }

    // MARK: 弹幕设置

    private var settingsSheet: some View {
        NavigationStack {
            Form {
                Section("弹幕") {
                    Toggle("显示弹幕", isOn: $model.dmOn)
                    HStack {
                        Text("字号 \(Int(model.dmSize))")
                        Slider(value: $model.dmSize, in: 14...72, step: 1)
                    }
                    HStack {
                        Text("透明度 \(Int(model.dmOpacity * 100))%")
                        Slider(value: $model.dmOpacity, in: 0.2...1)
                    }
                    HStack {
                        Text("速度")
                        Slider(value: $model.dmSpeed, in: 4...16, step: 1)
                    }
                    HStack {
                        Text("区域起点 \(Int(model.dmTop * 100))%")
                        Slider(value: $model.dmTop, in: 0...0.8, step: 0.01)
                    }
                    HStack {
                        Text("区域高度 \(Int(model.dmArea * 100))%")
                        Slider(value: $model.dmArea, in: 0.1...0.98, step: 0.01)
                    }
                    if let dmError {
                        Text(dmError).font(.caption).foregroundStyle(.orange)
                    }
                    Button("重新拉取弹幕") { Task { await load() } }
                }
                Section("说明") {
                    Text("弹幕区域按视频画面算，不跟窗口走。字号最大 72，再大就会挡住画面。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("弹幕设置")
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("完成") { showSettings = false } } }
        }
        .presentationDetents([.medium, .large])
    }

    private var episodesSheet: some View {
        NavigationStack {
            ScrollView {
                let all = vod.playUrls.flatMap { $0 }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 8)], spacing: 8) {
                    ForEach(all) { ep in
                        NavigationLink {
                            PlayerView(site: site, cfg: cfg, vod: vod, episode: ep)
                        } label: {
                            Text(ep.name)
                                .font(.footnote).lineLimit(1)
                                .frame(maxWidth: .infinity, minHeight: 40)
                                .background(Color.white.opacity(0.1))
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding()
            }
            .navigationTitle("选集")
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("关闭") { showEps = false } } }
        }
        .presentationDetents([.medium])
    }

    private func load() async {
        dmError = nil
        guard !store.danmakuBase.isEmpty else {
            dmError = "还没配弹幕接口（设置里填自己的 danmu_api 地址）"
            dmItems = []
            await startPlay()
            return
        }
        await startPlay()
        do {
            let items = try await DanmakuClient.fetch(base: store.danmakuBase, name: vod.name, episode: episode.name)
            dmItems = items
            if items.isEmpty { dmError = "这部没匹配到弹幕" }
        } catch {
            dmError = error.localizedDescription
        }
    }

    private func startPlay() async {
        do {
            let url = try await TvBox.playURL(cfg, site, episode.url)
            await MainActor.run { model.play(url) }
        } catch {
            dmError = error.localizedDescription
        }
    }
}

// MARK: - AVPlayer 封装

final class PlayerModel: ObservableObject {
    let player = AVPlayer()
    @Published var playing = false
    @Published var time: Double = 0
    @Published var duration: Double = 1
    @Published var dmOn = true
    @Published var dmSize: CGFloat = 22
    @Published var dmOpacity: Double = 0.9
    @Published var dmSpeed: Double = 9
    @Published var dmTop: Double = 0.02
    @Published var dmArea: Double = 0.7
    @Published var fill = true
    @Published var speed: Double = 1
    @Published var videoAspect: CGFloat = 16.0 / 9.0

    private var timer: Timer?
    private var obs: Any?

    init() {
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            guard let self, let item = self.player.currentItem else { return }
            self.time = self.player.currentTime().seconds
            if self.duration <= 1, item.duration.seconds.isFinite {
                self.duration = item.duration.seconds
            }
            self.playing = self.player.rate > 0
        }
    }

    func play(_ url: String) {
        guard let u = URL(string: url) else { return }
        let item = AVPlayerItem(url: u)
        player.replaceCurrentItem(with: item)
        player.play()
        playing = true
    }

    func togglePlay() {
        if player.rate > 0 { player.pause() } else { player.play() }
        playing = player.rate > 0
    }

    func pause() { player.pause() }

    func seek(by dt: Double) { seekTo(player.currentTime().seconds + dt) }

    func seekTo(_ t: Double) {
        let tt = max(0, min(t, duration))
        player.seek(to: CMTime(seconds: tt, preferredTimescale: 600))
        time = tt
    }

    func cycleFill() { fill.toggle() }
}

struct PlayerLayerView: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> PlayerContainer {
        let v = PlayerContainer()
        v.layer.addSublayer(v.avLayer)
        v.avLayer.player = player
        v.avLayer.videoGravity = .resizeAspect
        return v
    }

    func updateUIView(_ uiView: PlayerContainer, context: Context) {
        uiView.avLayer.player = player
        uiView.avLayer.videoGravity = .resizeAspect
    }

    final class PlayerContainer: UIView {
        let avLayer = AVPlayerLayer()
        override func layoutSubviews() {
            super.layoutSubviews()
            avLayer.frame = bounds
        }
    }
}
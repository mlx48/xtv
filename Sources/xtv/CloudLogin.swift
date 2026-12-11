import SwiftUI
import WebKit

// MARK: - 网盘定义

enum CloudSite: String, CaseIterable, Identifiable {
    case quark, uc, pan115, baidu
    var id: String { rawValue }

    var name: String {
        switch self {
        case .quark: return "夸克"
        case .uc: return "UC"
        case .pan115: return "115"
        case .baidu: return "百度"
        }
    }

    var loginURL: URL {
        switch self {
        case .quark: return URL(string: "https://pan.quark.cn")!
        case .uc: return URL(string: "https://drive.uc.cn")!
        case .pan115: return URL(string: "https://115.com")!
        case .baidu: return URL(string: "https://pan.baidu.com")!
        }
    }

    var domain: String {
        switch self {
        case .quark: return "quark.cn"
        case .uc: return "uc.cn"
        case .pan115: return "115.com"
        case .baidu: return "baidu.com"
        }
    }

    /// 爬虫读取的 prefs 键
    var prefKeys: [String] {
        switch self {
        case .quark: return ["Wex_quark_cookie", "Wex_Quark_Cookie"]
        case .uc: return ["Wex_ucpan_cookie", "Wex_uc_cookie"]
        case .pan115: return ["Wex_115_cookie", "Wex_pan115_cookie"]
        case .baidu: return ["Wex_baidu_cookie"]
        }
    }
}

// MARK: - 共享 WebView

@MainActor
final class CloudWeb {
    static let shared = CloudWeb()
    let webView: WKWebView = {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .default()
        let w = WKWebView(frame: .zero, configuration: cfg)
        w.customUserAgent = Net.ua
        w.allowsBackForwardNavigationGestures = true
        return w
    }()

    func cookieString(for site: CloudSite) async -> String {
        await withCheckedContinuation { cont in
            webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { list in
                let matched = list
                    .filter { $0.domain.contains(site.domain) }
                    .map { "\($0.name)=\($0.value)" }
                cont.resume(returning: matched.joined(separator: "; "))
            }
        }
    }
}

struct WebViewBox: NSViewRepresentable {
    let url: URL

    final class Coord {
        var loaded: URL?
    }

    func makeCoordinator() -> Coord { Coord() }

    func makeNSView(context: Context) -> WKWebView {
        let w = CloudWeb.shared.webView
        load(w, context: context)
        return w
    }

    // 复用同一个 WKWebView 实例，切换网盘时必须自己重新 load，否则页面还停在上一家
    func updateNSView(_ nsView: WKWebView, context: Context) {
        guard context.coordinator.loaded != url else { return }
        load(nsView, context: context)
    }

    private func load(_ w: WKWebView, context: Context) {
        context.coordinator.loaded = url
        w.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30))
    }
}

// MARK: - 登录窗口

struct CloudLoginView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var site: CloudSite = .quark
    @State private var manual = ""
    @State private var status = "在下方网页里登录，登录完点「提取 Cookie」"
    @State private var working = false

    init(site: CloudSite = .quark) {
        _site = State(initialValue: site)
    }

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Picker("", selection: $site) {
                    ForEach(CloudSite.allCases) { s in Text(s.name).tag(s) }
                }
                .pickerStyle(.segmented)
                .frame(width: 320)
                Text(status).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
            }

            WebViewBox(url: site.loginURL)
                .frame(minWidth: 1100, minHeight: 640)
                .clipShape(RoundedRectangle(cornerRadius: 8))

            HStack(spacing: 8) {
                TextField("已登录的话，点右边提取；也可直接粘贴 Cookie", text: $manual)
                    .textFieldStyle(.roundedBorder)
                Button(working ? "处理中…" : "提取 Cookie") { Task { await extract() } }
                    .disabled(working)
                Button("保存粘贴值") { Task { await save(manual, note: "已保存手填 Cookie") } }
                    .disabled(manual.trimmingCharacters(in: .whitespaces).isEmpty)
                Spacer()
                Button("关闭") { dismiss() }
            }
        }
        .padding(16)
        .frame(width: 1240, height: 800)
        .onChange(of: site) { _ in
            status = "在下方网页里登录，登录完点「提取 Cookie」"
            manual = ""
        }
    }

    private func extract() async {
        working = true
        defer { working = false }
        let c = await CloudWeb.shared.cookieString(for: site)
        if c.isEmpty {
            status = "没抓到 \(site.name) 的 Cookie，确认已登录"
            return
        }
        manual = c
        await save(c, note: "已提取 \(site.name) Cookie（\(c.count) 字符）")
    }

    private func save(_ value: String, note: String) async {
        let v = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !v.isEmpty else { return }
        var okAll = true
        for key in site.prefKeys {
            do { try await Sidecar.shared.setPref(key: key, value: v) }
            catch { okAll = false }
        }
        status = okAll ? note : "写入失败，检查引擎是否在运行"
    }
}

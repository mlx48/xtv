import SwiftUI

/// 配置中心：直接读写爬虫的 SharedPreferences 键值。
/// TVBox 里很多网盘/DIY 站点要求填站点私有参数（服务器地址、账号、授权码），
/// 这些值最终落在 spider 的 prefs 里，键名形如 `Wex_*`。这里给一个通用编辑器。
struct ConfigCenterView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var prefName = "NewWexFnw_preferences"
    @State private var items: [(key: String, value: String)] = []
    @State private var newKey = ""
    @State private var newValue = ""
    @State private var busy = false
    @State private var tip = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Text("配置中心").font(.title3.bold())
                Spacer()
                Button { Task { await load() } } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.borderless).help("从引擎重新读取")
                Button { dismiss() } label: { Image(systemName: "xmark.circle.fill").font(.title3) }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
            }
            .padding(16)

            HStack(spacing: 8) {
                Text("prefs").font(.caption).foregroundStyle(.secondary)
                TextField("NewWexFnw_preferences", text: $prefName)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11, design: .monospaced))
                    .frame(width: 260)
                Button("读取") { Task { await load() } }.controlSize(.small)
                Spacer()
                if busy { ProgressView().controlSize(.small) }
            }
            .padding(.horizontal, 16).padding(.bottom, 8)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(items, id: \.key) { it in
                        HStack(alignment: .top, spacing: 10) {
                            Text(it.key)
                                .font(.system(size: 11, design: .monospaced))
                                .frame(width: 190, alignment: .leading)
                                .lineLimit(2)
                            Text(it.value.count > 60 ? String(it.value.prefix(60)) + "…" : it.value)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .lineLimit(2)
                            Button("清除") { Task { await save(it.key, "") } }
                                .buttonStyle(.borderless).controlSize(.mini)
                        }
                        .padding(.horizontal, 16).padding(.vertical, 7)
                        Divider()
                    }
                    if items.isEmpty && !busy {
                        Text("还没有键值。下面新增一条试试。")
                            .font(.caption).foregroundStyle(.secondary)
                            .padding(16)
                    }
                }
            }

            Divider()

            HStack(spacing: 8) {
                TextField("键名，如 Wex_DiyVod_url", text: $newKey)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11, design: .monospaced))
                    .frame(width: 220)
                TextField("值", text: $newValue)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11, design: .monospaced))
                Button("写入") {
                    let k = newKey.trimmingCharacters(in: .whitespaces)
                    guard !k.isEmpty else { return }
                    Task {
                        await save(k, newValue)
                        newKey = ""; newValue = ""
                    }
                }
                .buttonStyle(.borderedProminent).controlSize(.small)
            }
            .padding(16)

            if !tip.isEmpty {
                Text(tip).font(.caption).foregroundStyle(.secondary)
                    .padding(.horizontal, 16).padding(.bottom, 12)
            }
        }
        .frame(width: 720, height: 520)
        .task { await load() }
    }

    private func load() async {
        busy = true
        let d = await Sidecar.shared.dumpPrefs(prefName: prefName)
        items = d.map { (key: $0.key, value: $0.value) }.sorted { $0.key < $1.key }
        busy = false
        tip = "共 \(items.count) 条。改动立即写进引擎，站点重新加载后生效。"
    }

    private func save(_ key: String, _ value: String) async {
        do {
            try await Sidecar.shared.setPref(key: key, value: value, prefName: prefName)
            await load()
        } catch {
            tip = "写入失败：\(error.localizedDescription)"
        }
    }
}
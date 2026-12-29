import SwiftUI

/// 記録の送信の設定。
///
/// 送り先と名前は「保存して送る」を押すまで反映しない。
/// 打っている途中の URL や名前で送ってしまうと、受け取る側に余計な記録が残るため。
struct SyncTab: View {
    @EnvironmentObject private var settingsStore: SettingsStore
    @ObservedObject private var sync = RecordSync.shared

    @State private var url = ""
    @State private var sourceName = ""
    @State private var headers = ""
    @State private var message: String?
    @State private var isSaving = false

    var body: some View {
        Form {
            Section {
                TextField("送り先の URL", text: $url, prompt: Text("https://example.com/api/records"))
                TextField("この Mac の名前", text: $sourceName, prompt: Text("仕事用"))
            } header: {
                Text("送り先")
            } footer: {
                Text("1日に休憩した合計の分数を、休憩のたびに送ります。送るのは日付・この Mac の名前・分数だけです。"
                     + "空欄なら何も送りません。初めて送るときは、直近\(SyncPlan.dayCount)日分もまとめて送ります。")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                TextEditor(text: $headers)
                    .font(.system(.caption, design: .monospaced))
                    .frame(height: 64)
                Button("保存済みのヘッダーを消す", role: .destructive) { clearHeaders() }
                    .disabled(isSaving)
            } header: {
                Text("認証ヘッダー（必要な場合だけ）")
            } footer: {
                Text("「名前: 値」を1行に1つ書きます。キーチェーンに保存し、保存したあとはここに表示しません。"
                     + "空欄のまま保存すると、前に保存したものをそのまま使います。")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                HStack {
                    Button("保存して送る") { save() }.disabled(isSaving)
                    Spacer()
                    statusView
                }
                if let message {
                    Text(message).font(.caption).foregroundStyle(.orange)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear {
            url = settingsStore.settings.syncURL
            sourceName = settingsStore.settings.syncSourceName
        }
    }

    @ViewBuilder
    private var statusView: some View {
        switch sync.status {
        case .idle:
            Text("送っていない記録はありません").font(.caption).foregroundStyle(.secondary)
                .opacity(settingsStore.settings.syncURL.isEmpty ? 0 : 1)
        case .sending:
            Text("送っています…").font(.caption).foregroundStyle(.secondary)
        case .succeeded(let date):
            Label("\(date.formatted(date: .omitted, time: .shortened)) に送りました", systemImage: "checkmark.circle")
                .font(.caption).foregroundStyle(.green)
        case .failed(let reason):
            Label(reason, systemImage: "exclamationmark.triangle")
                .font(.caption).foregroundStyle(.orange)
        }
    }

    private func save() {
        let newURL = url.trimmingCharacters(in: .whitespacesAndNewlines)
        let newName = sourceName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !newURL.isEmpty {
            guard SyncPlan.endpoint(from: newURL) != nil else {
                message = "送り先は https:// で始まる URL にしてください"
                return
            }
            guard !newName.isEmpty else {
                message = "この Mac の名前を入れてください"
                return
            }
        }
        guard let parsed = SyncPlan.headers(from: headers) else {
            message = "認証ヘッダーは「名前: 値」の形で、1行に1つ書いてください"
            return
        }
        message = nil
        let text = parsed.isEmpty ? nil : headers
        isSaving = true
        Task {
            defer { isSaving = false }
            do {
                settingsStore.settings.syncURL = newURL
                settingsStore.settings.syncSourceName = newName
                if let text {
                    try await sync.saveHeaders(text)
                    headers = ""
                } else {
                    sync.syncNow()
                }
            } catch {
                message = error.localizedDescription
            }
        }
    }

    private func clearHeaders() {
        isSaving = true
        Task {
            defer { isSaving = false }
            do {
                try await sync.saveHeaders("")
                headers = ""
                message = "保存済みのヘッダーを消しました"
            } catch {
                message = error.localizedDescription
            }
        }
    }
}

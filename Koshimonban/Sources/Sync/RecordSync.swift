import Foundation
import Combine

/// 1日の休憩の分数を、設定した URL へ送る。
///
/// 送り先とこの Mac の名前が両方入っているときだけ動く。既定では何も送らない。
///
/// 失敗しても発動や記録には一切影響させない。送れなかった日は「まだ送っていない日」として
/// 残り、次の休憩のあとか1時間後にまとめて送り直す。
@MainActor
final class RecordSync: ObservableObject {

    static let shared = RecordSync()

    enum Status: Equatable {
        case idle
        case sending
        case succeeded(Date)
        case failed(String)
    }

    @Published private(set) var status: Status = .idle

    /// どの送り先に、どの日を何分で送ったか。送り先か名前が変わったら最初から送り直す。
    private struct SentState: Codable {
        var url = ""
        var source = ""
        var days: [String: Double] = [:]
    }

    private var sent: SentState
    private var cachedHeaders: [(name: String, value: String)]?
    private var isRunning = false
    private var needsRerun = false
    private var timer: Timer?

    private init() {
        sent = (try? JSONDecoder().decode(SentState.self, from: Data(contentsOf: AppPaths.syncStateFile)))
            ?? SentState()
    }

    func start() {
        let timer = Timer(timeInterval: 60 * 60, repeats: true) { _ in
            MainActor.assumeIsolated { RecordSync.shared.syncNow() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        syncNow()
    }

    /// 送っていない日があれば送る。送っている最中に呼ばれたら、終わってからもう一度だけ見直す。
    func syncNow() {
        guard !isRunning else {
            needsRerun = true
            return
        }
        isRunning = true
        Task {
            repeat {
                needsRerun = false
                await run()
            } while needsRerun
            isRunning = false
        }
    }

    /// 認証ヘッダーを保存して、すぐ送ってみる
    func saveHeaders(_ text: String) async throws {
        try await Task.detached { try SyncCredentialStore.save(text) }.value
        cachedHeaders = nil
        syncNow()
    }

    // MARK: 送信

    private func run() async {
        let settings = SettingsStore.shared.settings
        let source = settings.syncSourceName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = SyncPlan.endpoint(from: settings.syncURL), !source.isEmpty else {
            status = .idle
            return
        }
        if sent.url != url.absoluteString || sent.source != source {
            sent = SentState(url: url.absoluteString, source: source)
        }

        let pending = SyncPlan.pending(totals: recentTotals(), sent: sent.days)
        guard !pending.isEmpty else {
            if case .failed = status { status = .idle }
            return
        }

        status = .sending
        do {
            let headers = try await loadHeaders()
            var rejected: String?
            for item in pending {
                let code = try await post(day: item.day, minutes: item.minutes,
                                          source: source, to: url, headers: headers)
                switch code {
                case 200..<300:
                    sent.days[item.day] = item.minutes
                    saveState()
                case 400, 422:
                    // その日の中身だけが断られた。ほかの日まで止めない。
                    rejected = "\(item.day) の分が受け付けられませんでした（\(code)）"
                case 300..<400, 401, 403:
                    throw SyncError(message: "認証に失敗しました（\(code)）。認証ヘッダーを確かめてください")
                default:
                    throw SyncError(message: "送り先がエラーを返しました（\(code)）")
                }
            }
            status = rejected.map { .failed($0) } ?? .succeeded(Date())
        } catch {
            status = .failed(error.localizedDescription)
            NSLog("[Koshimonban] 記録を送れませんでした: %@", error.localizedDescription)
        }
    }

    private struct SyncError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    private func recentTotals() -> [String: Double] {
        var totals: [String: Double] = [:]
        for offset in 0..<SyncPlan.dayCount {
            guard let date = Calendar.current.date(byAdding: .day, value: -offset, to: Date()) else { continue }
            totals[LogStore.dayKey(for: date)] = SyncPlan.minutes(for: LogStore.shared.records(for: date))
        }
        return totals
    }

    private func loadHeaders() async throws -> [(name: String, value: String)] {
        if let cachedHeaders { return cachedHeaders }
        let text = try await Task.detached { try SyncCredentialStore.load() }.value ?? ""
        let headers = SyncPlan.headers(from: text) ?? []
        cachedHeaders = headers
        return headers
    }

    private func post(day: String, minutes: Double, source: String, to url: URL,
                      headers: [(name: String, value: String)]) async throws -> Int {
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        for header in headers { request.setValue(header.value, forHTTPHeaderField: header.name) }
        request.httpBody = try SyncPlan.body(day: day, source: source, minutes: minutes)
        let (_, response) = try await Self.session.data(for: request, delegate: RedirectBlocker())
        return (response as? HTTPURLResponse)?.statusCode ?? 0
    }

    /// クッキーやキャッシュをディスクに残さない
    private static let session = URLSession(configuration: .ephemeral)

    private func saveState() {
        // 残すのは送る範囲の日だけでよい。古い日はもう見ない。
        let recent = sent.days.sorted { $0.key > $1.key }.prefix(SyncPlan.dayCount * 2)
        sent.days = Dictionary(uniqueKeysWithValues: recent.map { ($0.key, $0.value) })
        do {
            try JSONEncoder().encode(sent).write(to: AppPaths.syncStateFile, options: .atomic)
        } catch {
            NSLog("[Koshimonban] 送信の状態を保存できませんでした: %@", error.localizedDescription)
        }
    }
}

/// リダイレクトを追わない。
///
/// 追うと、認証ヘッダーが設定した送り先とは別のホストへ渡ってしまうことがある。
private final class RedirectBlocker: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

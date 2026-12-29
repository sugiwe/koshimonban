import Foundation

/// 記録の送信のうち、副作用のない部分。何を・どの形で送るかだけを決める。
///
/// 送るのは「その日に休憩した合計の分数」だけ。時刻・スキップの理由・動画名は送らない。
/// 1回ごとではなく1日の合計を送るので、何度送り直しても受け取る側で二重にならない。
enum SyncPlan {

    /// さかのぼって送る日数（今日を含む）
    static let dayCount = 30

    /// これより短い日は送らない。開いてすぐ閉じただけの日を「やった日」にしないため。
    static let minimumSeconds = 30

    /// その日の合計の分数（小数第1位まで）。送るほどの記録が無ければ nil。
    static func minutes(for records: [BreakRecord]) -> Double? {
        let seconds = records
            .filter { $0.result.countsAsAchieved && $0.videoTitle != BreakRecord.dummyVideoTitle }
            .reduce(0) { $0 + max(0, $1.shownSeconds) }
        guard seconds >= minimumSeconds else { return nil }
        return (Double(seconds) / 6).rounded() / 10
    }

    /// まだ送っていない日と、送ったあとに増えた日。新しい日から並べる。
    static func pending(totals: [String: Double], sent: [String: Double]) -> [(day: String, minutes: Double)] {
        totals
            .filter { sent[$0.key] != $0.value }
            .sorted { $0.key > $1.key }
            .map { (day: $0.key, minutes: $0.value) }
    }

    struct Payload: Encodable {
        let app = "koshimonban"
        let date: String
        let source: String
        let minutes: Double
    }

    static func body(day: String, source: String, minutes: Double) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(Payload(date: day, source: source, minutes: minutes))
    }

    /// 送り先として使える URL か。認証ヘッダーを平文で流さないよう https だけを通す。
    /// 手元での動作確認のため、自分自身（localhost）だけは http も許す。
    static func endpoint(from text: String) -> URL? {
        guard let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
              let host = url.host, !host.isEmpty else { return nil }
        switch url.scheme?.lowercased() {
        case "https": return url
        case "http" where host == "localhost" || host == "127.0.0.1": return url
        default: return nil
        }
    }

    /// 「名前: 値」を1行に1つ書いたものを読む。1行でも読めなければ全体を nil にする。
    static func headers(from text: String) -> [(name: String, value: String)]? {
        let allowed = CharacterSet(charactersIn:
            "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_")
        var result: [(name: String, value: String)] = []
        for line in text.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }
            guard let colon = trimmed.firstIndex(of: ":") else { return nil }
            let name = trimmed[..<colon].trimmingCharacters(in: .whitespaces)
            let value = trimmed[trimmed.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty, !value.isEmpty,
                  name.unicodeScalars.allSatisfy(allowed.contains) else { return nil }
            result.append((name: name, value: value))
        }
        return result
    }
}

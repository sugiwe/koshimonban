import Foundation

var failures = 0
func check(_ label: String, _ actual: String, _ expected: String) {
    if actual == expected {
        print("  OK   \(label)")
    } else {
        print("  FAIL \(label)\n         期待: \(expected)\n         実際: \(actual)")
        failures += 1
    }
}

func record(_ result: BreakResult, _ seconds: Int, title: String? = nil) -> BreakRecord {
    let time = TimeOfDay(hour: 10, minute: 0)
    return BreakRecord(scheduledAt: time, firedAt: time, result: result, shownSeconds: seconds, videoTitle: title)
}
func minutes(_ records: [BreakRecord]) -> String {
    SyncPlan.minutes(for: records).map { "\($0)" } ?? "なし"
}

print("\n=== 送る分数 ===")
check("完了と短縮を合計する", minutes([record(.completed, 180), record(.short, 90)]), "4.5")
check("スキップ・取りこぼし・一時停止は数えない",
      minutes([record(.completed, 180), record(.skipped, 60), record(.missed, 60), record(.paused, 60)]), "3.0")
check("小数第1位に丸める", minutes([record(.completed, 100)]), "1.7")
check("記録が無い日は送らない", minutes([]), "なし")
check("30秒に満たない日は送らない", minutes([record(.short, 29)]), "なし")
check("30秒からは送る", minutes([record(.short, 30)]), "0.5")
check("ダミーデータは送らない", minutes([record(.completed, 180, title: BreakRecord.dummyVideoTitle)]), "なし")

print("\n=== 送る日 ===")
func pending(_ totals: [String: Double], _ sent: [String: Double]) -> String {
    SyncPlan.pending(totals: totals, sent: sent).map { "\($0.day)=\($0.minutes)" }.joined(separator: " ")
}
check("送っていない日と、増えた日だけを新しい順に",
      pending(["2026-12-27": 3, "2026-12-28": 6, "2026-12-29": 9], ["2026-12-27": 3, "2026-12-28": 3]),
      "2026-12-29=9.0 2026-12-28=6.0")
check("全部送ってあれば何もしない", pending(["2026-12-29": 9], ["2026-12-29": 9]), "")

print("\n=== 送る形 ===")
check("日付・名前・分数だけが入る",
      String(data: try! SyncPlan.body(day: "2026-12-29", source: "仕事用", minutes: 4.5), encoding: .utf8)!,
      #"{"app":"koshimonban","date":"2026-12-29","minutes":4.5,"source":"仕事用"}"#)

print("\n=== 送り先 ===")
func endpoint(_ text: String) -> String { SyncPlan.endpoint(from: text)?.absoluteString ?? "使えない" }
check("https は使える", endpoint(" https://example.com/api "), "https://example.com/api")
check("http は使えない", endpoint("http://example.com/api"), "使えない")
check("localhost に見せかけた http は使えない", endpoint("http://localhost.example.com/"), "使えない")
check("自分自身なら http でもよい", endpoint("http://localhost:5173/api"), "http://localhost:5173/api")
check("空欄は使えない", endpoint(""), "使えない")

print("\n=== 認証ヘッダー ===")
func headers(_ text: String) -> String {
    SyncPlan.headers(from: text)?.map { "\($0.name)=\($0.value)" }.joined(separator: ",") ?? "読めない"
}
check("1行に1つ、空行は飛ばす", headers("A-Id: x.y\n\n  B-Secret:z \n"), "A-Id=x.y,B-Secret=z")
check("値の中のコロンは残す", headers("Authorization: Basic a:b"), "Authorization=Basic a:b")
check("コロンが無ければ読めない", headers("abc"), "読めない")
check("値が空なら読めない", headers("A:"), "読めない")
check("空欄は0件", headers(""), "")

print("\n=== 設定 ===")
let old = try! JSONDecoder().decode(AppSettings.self, from: Data(#"{"version":2}"#.utf8))
check("前の設定ファイルを読んでも、何も送らない", "[\(old.syncURL)][\(old.syncSourceName)]", "[][]")

print("")
if failures == 0 {
    print("すべて期待どおりです（\(failures) 件の失敗）")
} else {
    print("\(failures) 件が期待と違います")
    exit(1)
}

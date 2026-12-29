import Foundation
import Security

/// 送信に使う認証ヘッダーの置き場所。
///
/// settings.json は人が開いて読む前提のファイルなので、秘密の値は混ぜず Keychain に置く。
///
/// 読み書きすると macOS が許可を求めるダイアログを出すことがあり、その間は呼び出しが戻らない。
/// **メインスレッドから呼ばないこと。** 発動の判定まで止まってしまう。
enum SyncCredentialStore {

    private static let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "net.sugiwe.koshimonban.sync",
        kSecAttrAccount as String: "headers",
    ]

    struct KeychainError: LocalizedError {
        let status: OSStatus
        var errorDescription: String? {
            let detail = SecCopyErrorMessageString(status, nil) as String? ?? "\(status)"
            return "キーチェーンを使えませんでした（\(detail)）"
        }
    }

    /// 保存されていなければ nil
    static func load() throws -> String? {
        var request = query
        request[kSecReturnData as String] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data else { throw KeychainError(status: status) }
        return String(data: data, encoding: .utf8)
    }

    /// 空なら消す
    static func save(_ text: String) throws {
        // 更新ではなく入れ直す。アプリを入れ替えて署名が変わったあとでも、
        // 新しいアプリの持ち物として作り直されるため。
        let deleted = SecItemDelete(query as CFDictionary)
        guard deleted == errSecSuccess || deleted == errSecItemNotFound else {
            throw KeychainError(status: deleted)
        }
        guard !text.isEmpty else { return }
        var item = query
        item[kSecValueData as String] = Data(text.utf8)
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else { throw KeychainError(status: status) }
    }
}

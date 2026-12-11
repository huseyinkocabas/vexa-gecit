import Foundation
import Security

/// Kod imzası kimliği (cdhash) yardımcıları. Yardımcı, soketin karşı ucundaki süreci
/// kurulumda sabitlenen Geçit uygulamasının cdhash'iyle karşılaştırmak için kullanır.
public enum CodeIdentity {
    static func hex(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined() }

    public static func cdhash(of staticCode: SecStaticCode) -> String? {
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(staticCode, [], &info) == errSecSuccess,
              let dict = info as? [String: Any],
              let unique = dict[kSecCodeInfoUnique as String] as? Data else { return nil }
        return hex(unique)
    }

    public static func cdhash(path: URL) -> String? {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(path as CFURL, [], &code) == errSecSuccess, let code else { return nil }
        return cdhash(of: code)
    }

    public static func selfCDHash() -> String? {
        var me: SecCode?
        var code: SecStaticCode?
        guard SecCodeCopySelf([], &me) == errSecSuccess, let me,
              SecCodeCopyStaticCode(me, [], &code) == errSecSuccess, let code else { return nil }
        return cdhash(of: code)
    }

    /// Unix soketinin karşı ucundaki sürecin çalışan kodu geçerliyse cdhash'ini döndürür.
    /// Audit token kullanılır; PID yeniden kullanımıyla aldatılamaz.
    public static func peerCDHash(socket fd: Int32) -> String? {
        var token = audit_token_t()
        var len = socklen_t(MemoryLayout<audit_token_t>.size)
        guard getsockopt(fd, SOL_LOCAL, LOCAL_PEERTOKEN, &token, &len) == 0 else { return nil }
        let tokenData = withUnsafeBytes(of: &token) { Data($0) }
        var code: SecCode?
        let attrs = [kSecGuestAttributeAudit: tokenData] as CFDictionary
        guard SecCodeCopyGuestWithAttributes(nil, attrs, [], &code) == errSecSuccess, let code,
              SecCodeCheckValidity(code, [], nil) == errSecSuccess else { return nil }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else { return nil }
        return cdhash(of: staticCode)
    }
}

import Foundation

public enum PAC {
    /// Builds a PAC script for the selected services. No system DNS queries.
    ///
    /// Deliberately avoids `dnsResolve`/`isInNet`: those would make the browser resolve
    /// names through the (poisoned) system DNS and slow down every request.
    /// The trailing `DIRECT` means a dead engine degrades to the normal (blocked) path
    /// instead of breaking the network.
    public static func script(port: UInt16, suffixes: [String] = DiscordDomains.suffixes, exactHosts: [String] = []) -> String {
        let conditions = (suffixes
            .map { "h == \"\($0)\" || dnsDomainIs(h, \".\($0)\")" }
            + exactHosts.map { "h == \"\($0)\"" })
            .joined(separator: " ||\n        ")
        // Hiç hizmet seçili değilse geçerli bir betik yine üretilir; her şey doğrudan gider.
        let condition = conditions.isEmpty ? "false" : conditions
        return """
        function FindProxyForURL(url, host) {
          var h = host.toLowerCase();
          if (h.charAt(h.length - 1) == ".") h = h.slice(0, -1);
          if (\(condition)) {
            return "PROXY \(Gecit.loopbackHost):\(port); DIRECT";
          }
          return "DIRECT";
        }

        """
    }
}

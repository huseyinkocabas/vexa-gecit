import Foundation
import Testing
import GecitCore
@testable import GecitAppCore

/// "Ağımı Tara" karar kuralları. Ağa çıkmaz; yalnızca ölçüm sonuçlarının yorumunu dener.
@Suite struct NetworkScanTests {
    private let real = ["162.159.138.232", "162.159.128.233"]

    @Test func dnsFindingDetectsBlockPageAndMissingAnswers() {
        // Türkiye'deki engel sayfası adresi: TLS doğrulanmaz, gerçek adrese ise TLS geçer.
        #expect(NetworkScanAnalysis.dnsFinding(system: ["195.175.254.2"], encrypted: real,
                                               systemTLS: .reset, encryptedTLS: .connected(ms: 40)) == .wrongAddress)
        // Engel sayfası başka bir sertifika sunuyorsa da yanlış adrestir (DPI olsa bile).
        #expect(NetworkScanAnalysis.dnsFinding(system: ["195.175.254.2"], encrypted: real,
                                               systemTLS: .certificate, encryptedTLS: .reset) == .wrongAddress)
        #expect(NetworkScanAnalysis.dnsFinding(system: ["127.0.0.1"], encrypted: real, systemTLS: nil, encryptedTLS: nil) == .wrongAddress)
        #expect(NetworkScanAnalysis.dnsFinding(system: ["0.0.0.0"], encrypted: nil, systemTLS: nil, encryptedTLS: nil) == .wrongAddress)
        #expect(NetworkScanAnalysis.dnsFinding(system: nil, encrypted: real, systemTLS: nil, encryptedTLS: nil) == .noAnswer)
        #expect(NetworkScanAnalysis.dnsFinding(system: [], encrypted: nil, systemTLS: nil, encryptedTLS: nil) == .unknown)
    }

    @Test func dnsFindingAcceptsSameOrNearbyCDNAddresses() {
        #expect(NetworkScanAnalysis.dnsFinding(system: ["162.159.128.233"], encrypted: real, systemTLS: nil, encryptedTLS: .reset) == .correct)
        // Aynı /16 bloğu: CDN başka bir uç vermiş.
        #expect(NetworkScanAnalysis.dnsFinding(system: ["162.159.200.1"], encrypted: real, systemTLS: .reset, encryptedTLS: .reset) == .correct)
        // Farklı blok ama sertifika doğrulandı: gerçek sunucu.
        #expect(NetworkScanAnalysis.dnsFinding(system: ["104.16.1.1"], encrypted: real, systemTLS: .connected(ms: 20), encryptedTLS: nil) == .correct)
        // Farklı blok, ikisi de DPI ile kesiliyor: DNS hakkında karar verilemez.
        #expect(NetworkScanAnalysis.dnsFinding(system: ["104.16.1.1"], encrypted: real, systemTLS: .reset, encryptedTLS: .reset) == .unknown)
    }

    @Test func directFindingSeparatesDPIFromAddressBlocks() {
        #expect(NetworkScanAnalysis.directFinding(tcp: .connected(ms: 13), tls: .connected(ms: 40)) == .open)
        #expect(NetworkScanAnalysis.directFinding(tcp: .connected(ms: 13), tls: .reset) == .dpi)
        #expect(NetworkScanAnalysis.directFinding(tcp: .connected(ms: 13), tls: .timeout) == .dpi)
        #expect(NetworkScanAnalysis.directFinding(tcp: .connected(ms: 13), tls: .certificate) == .tampered)
        #expect(NetworkScanAnalysis.directFinding(tcp: .timeout, tls: .timeout) == .ipBlocked)
        #expect(NetworkScanAnalysis.directFinding(tcp: .refused, tls: nil) == .ipBlocked)
        #expect(NetworkScanAnalysis.directFinding(tcp: nil, tls: nil) == .unknown)
        #expect(NetworkScanAnalysis.directFinding(tcp: .connected(ms: 13), tls: .other("TLS -1")) == .unknown)
    }

    @Test func recommendationPrefersLeastInvasiveWorkingProfile() {
        // Gerçek tarama sonucu (20 Aralık 2026): DNS düzeltme yetmiyor, bölme profilleri geçiyor.
        let measured = [
            StrategyResult(strategy: .tlsRecordSNI, passed: 4, total: 4, latency: 141),
            StrategyResult(strategy: .tlsRecordFirst, passed: 4, total: 4, latency: 93),
            StrategyResult(strategy: .tlsRecordSNITCP, passed: 4, total: 4, latency: 102),
            StrategyResult(strategy: .dnsOnly, passed: 0, total: 4),
        ]
        #expect(NetworkScanAnalysis.recommend(measured) == .tlsRecordFirst)
        // DNS düzeltme yetiyorsa paketlere dokunmayan profil önerilir.
        let dnsEnough = [
            StrategyResult(strategy: .tlsRecordSNI, passed: 4, total: 4, latency: 60),
            StrategyResult(strategy: .dnsOnly, passed: 4, total: 4, latency: 90),
        ]
        #expect(NetworkScanAnalysis.recommend(dnsEnough) == .dnsOnly)
        // Daha müdahaleli profil ancak belirgin biçimde hızlıysa seçilir.
        let tcpFaster = [
            StrategyResult(strategy: .tlsRecordSNI, passed: 4, total: 4, latency: 200),
            StrategyResult(strategy: .tlsRecordSNITCP, passed: 4, total: 4, latency: 120),
        ]
        #expect(NetworkScanAnalysis.recommend(tcpFaster) == .tlsRecordSNITCP)
        #expect(NetworkScanAnalysis.recommend([StrategyResult(strategy: .tlsRecordSNI, passed: 3, total: 4)]) == nil)
        #expect(NetworkScanAnalysis.recommend([StrategyResult(strategy: .dnsOnly, passed: 0, total: 0)]) == nil)
    }

    @Test func summaryExplainsBlockAndWorkingProfile() {
        #expect(NetworkScanAnalysis.summary(service: .discord, dns: .wrongAddress, direct: .dpi, recommended: .tlsRecordFirst, profilesTried: true)
                == "Discord bu ağda engelli: DNS yanlış adres veriyor ve DPI bağlantıyı kesiyor. Vexa Geçit ile çalışıyor: TLS kayıt bölme (baş).")
        #expect(NetworkScanAnalysis.summary(service: .roblox, dns: .correct, direct: .open, recommended: .dnsOnly, profilesTried: true)
                == "Engel yok: Roblox'a Vexa Geçit olmadan da ulaşılıyor.")
        #expect(NetworkScanAnalysis.summary(service: .discord, dns: .unknown, direct: .unknown, recommended: nil, profilesTried: true)
                == "Discord için engel türü belirlenemedi. Vexa Geçit profillerinin hiçbiri tüm kontrolleri geçmedi.")
        #expect(NetworkScanAnalysis.summary(service: .discord, dns: .noAnswer, direct: .unknown, recommended: nil, profilesTried: false)
                == "Discord bu ağda engelli: DNS yanıt vermiyor.")
    }

    @Test func logLineCarriesNoAddresses() {
        let scan = ServiceScan(service: .discord, systemAddresses: ["195.175.254.2"], encryptedAddresses: real,
                               dns: .wrongAddress, direct: .dpi, directDetail: "", profiles: [
                                StrategyResult(strategy: .tlsRecordSNI, passed: 4, total: 4, latency: 90)],
                               recommended: .tlsRecordSNI)
        let health = HealthScan(interface: "en0", hasIPv6: false, internet: .connected(ms: 120), latencyMs: 14,
                                systemDNSMs: 30, provider: .cloudflare, encryptedDNS: .connected(ms: 60))
        let report = NetworkScanReport(date: Date(), networkKey: "en0|192.168.1.1", health: health, services: [scan], engineError: nil)
        #expect(report.logLine.contains("discord[dns=wrongAddress dogrudan=dpi profiller=tlsrec-sni:4/4 oneri=tlsrec-sni]"))
        #expect(!report.logLine.contains("195.175"))
        #expect(!report.logLine.contains("192.168"))
        #expect(!report.logLine.contains("162.159"))
    }

    @Test func connectionErrorsMapToOutcomes() {
        #expect(NetworkScanner.outcome(for: .posix(.ECONNRESET)) == .reset)
        #expect(NetworkScanner.outcome(for: .posix(.ECONNREFUSED)) == .refused)
        #expect(NetworkScanner.outcome(for: .posix(.EHOSTUNREACH)) == .unreachable)
        #expect(NetworkScanner.outcome(for: .tls(-9806)) == .reset)
        #expect(NetworkScanner.outcome(for: .tls(-9843)) == .certificate)
        #expect(NetworkScanner.outcome(for: .tls(-9808)) == .certificate)
    }
}

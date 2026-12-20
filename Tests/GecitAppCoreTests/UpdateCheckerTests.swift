import Foundation
import Testing
import GecitCore
@testable import GecitAppCore

/// Güncelleme denetimi: sürüm karşılaştırma ve GitHub yanıtının güvenli okunması. Ağa çıkmaz.
@Suite struct UpdateCheckerTests {
    private func json(_ object: [String: Any]) -> Data {
        try! JSONSerialization.data(withJSONObject: object)
    }

    @Test func comparesVersionsNumerically() {
        #expect(UpdateChecker.isNewer("0.3.2", than: "0.3.1"))
        #expect(UpdateChecker.isNewer("0.10.0", than: "0.9.9"))
        #expect(UpdateChecker.isNewer("1.0", than: "0.99.99"))
        #expect(!UpdateChecker.isNewer("0.3.1", than: "0.3.1"))
        #expect(!UpdateChecker.isNewer("0.3", than: "0.3.0"))
        #expect(!UpdateChecker.isNewer("0.3.0", than: "0.3.1"))
        // Okunamayan sürümler hiçbir zaman "yeni" sayılmaz.
        #expect(!UpdateChecker.isNewer("0.4.0-beta", than: "0.3.1"))
        #expect(!UpdateChecker.isNewer("", than: "0.3.1"))
        #expect(!UpdateChecker.isNewer("1..2", than: "0.3.1"))
    }

    @Test func parsesLatestReleaseOfThisRepositoryOnly() {
        let good = json(["tag_name": "v0.3.2", "name": "Geçit 0.3.2", "draft": false, "prerelease": false,
                         "html_url": "https://github.com/huseyin/gecit/releases/tag/v0.3.2"])
        let info = UpdateChecker.parse(good, repository: "huseyin/gecit")
        #expect(info == ReleaseInfo(version: "0.3.2", name: "Geçit 0.3.2",
                                    pageURL: URL(string: "https://github.com/huseyin/gecit/releases/tag/v0.3.2")!))

        // Başka bir siteye ya da başka bir depoya giden sayfa adresi açılmaz.
        let otherHost = json(["tag_name": "v9.9.9", "html_url": "https://evil.example/huseyin/gecit/releases/tag/v9.9.9"])
        #expect(UpdateChecker.parse(otherHost, repository: "huseyin/gecit") == nil)
        let otherRepo = json(["tag_name": "v9.9.9", "html_url": "https://github.com/someone/else/releases/tag/v9.9.9"])
        #expect(UpdateChecker.parse(otherRepo, repository: "huseyin/gecit") == nil)
        let http = json(["tag_name": "v9.9.9", "html_url": "http://github.com/huseyin/gecit/releases/tag/v9.9.9"])
        #expect(UpdateChecker.parse(http, repository: "huseyin/gecit") == nil)

        // Taslak, ön sürüm ve okunamayan etiket yok sayılır.
        let pre = json(["tag_name": "v0.4.0", "prerelease": true, "html_url": "https://github.com/huseyin/gecit/releases/tag/v0.4.0"])
        #expect(UpdateChecker.parse(pre, repository: "huseyin/gecit") == nil)
        let weird = json(["tag_name": "son-surum", "html_url": "https://github.com/huseyin/gecit/releases/tag/son-surum"])
        #expect(UpdateChecker.parse(weird, repository: "huseyin/gecit") == nil)
        #expect(UpdateChecker.parse(Data("bozuk".utf8), repository: "huseyin/gecit") == nil)

        // Ad boşsa sürümden üretilir.
        let unnamed = json(["tag_name": "0.3.2", "name": "", "html_url": "https://github.com/huseyin/gecit/releases/tag/0.3.2"])
        #expect(UpdateChecker.parse(unnamed, repository: "huseyin/gecit")?.name == "Vexa Geçit 0.3.2")
    }

    @Test func validatesRepositoryName() {
        #expect(UpdateChecker.isValidRepository("huseyin/gecit"))
        #expect(UpdateChecker.isValidRepository("Vexa-Media/gecit.app"))
        #expect(!UpdateChecker.isValidRepository(""))
        #expect(!UpdateChecker.isValidRepository("gecit"))
        #expect(!UpdateChecker.isValidRepository("a/b/c"))
        #expect(!UpdateChecker.isValidRepository("../etc"))
        #expect(!UpdateChecker.isValidRepository("huseyin/ge cit"))
        #expect(!UpdateChecker.isValidRepository("hüseyin/gecit"))
        #expect(!UpdateChecker(repository: "").isConfigured)
    }

    @Test func checksAtMostOncePerDay() {
        let now = Date()
        #expect(UpdateChecker.isDue(lastCheck: nil, now: now))
        #expect(!UpdateChecker.isDue(lastCheck: now.addingTimeInterval(-3600), now: now))
        #expect(UpdateChecker.isDue(lastCheck: now.addingTimeInterval(-25 * 3600), now: now))
        #expect(UpdateChecker.isDue(lastCheck: now.addingTimeInterval(3600), now: now)) // saat geri alınmış
    }

    @Test func unconfiguredCheckerNeverTouchesNetwork() async {
        await #expect(throws: UpdateChecker.Failure.notConfigured) { try await UpdateChecker(repository: "").latest() }
    }
}

import Foundation
import Testing
@testable import NotchClipCore

@Suite struct SensitiveDetectorTests {
    @Test func cardNumbers() {
        #expect(SensitiveDetector.looksLikeCardNumber("4242 4242 4242 4242"))
        #expect(SensitiveDetector.looksLikeCardNumber("5555-5555-5555-4444"))
        #expect(SensitiveDetector.looksLikeCardNumber("378282246310005")) // 15-digit Amex test number
        #expect(!SensitiveDetector.looksLikeCardNumber("4242 4242 4242 4241")) // fails Luhn
        #expect(!SensitiveDetector.looksLikeCardNumber("123456")) // too short
        #expect(!SensitiveDetector.looksLikeCardNumber("Order 4242 4242 4242 4242"))
    }

    @Test func passwords() {
        #expect(SensitiveDetector.looksLikePassword("hT7#kq2!Lm"))
        #expect(SensitiveDetector.looksLikePassword("Summer2026!"))
        #expect(!SensitiveDetector.looksLikePassword("hello world"))
        #expect(!SensitiveDetector.looksLikePassword("https://Example.com/Path1"))
        #expect(!SensitiveDetector.looksLikePassword("someone@Example1.com"))
        #expect(!SensitiveDetector.looksLikePassword("password")) // one class only
        #expect(!SensitiveDetector.looksLikePassword("Ab1!")) // too short
        #expect(!SensitiveDetector.looksLikePassword("Plain sentence with Words 123"))
    }
}

@Suite struct HistoryLogicTests {
    func item(_ key: String, age: TimeInterval = 0, pinned: Bool = false, kind: ClipKind = .text, text: String? = nil) -> ClipItem {
        ClipItem(kind: kind, date: Date(timeIntervalSince1970: 1_000_000 - age), text: text ?? key, pinned: pinned, contentKey: key)
    }

    @Test func duplicateMovesToTopAndKeepsPin() {
        let a = item("a", age: 10, pinned: true)
        let b = item("b", age: 5)
        var repeatA = item("a", age: 0)
        repeatA.sourceAppName = "Safari"
        let result = HistoryLogic.insert(repeatA, into: [b, a], limit: 10)
        #expect(result.merged)
        #expect(result.items.map(\.contentKey) == ["a", "b"])
        #expect(result.items[0].id == a.id)
        #expect(result.items[0].pinned)
        #expect(result.items[0].sourceAppName == "Safari")
        #expect(result.items[0].date == repeatA.date)
    }

    @Test func newItemGoesFirst() {
        let result = HistoryLogic.insert(item("c"), into: [item("b", age: 5), item("a", age: 10)], limit: 10)
        #expect(!result.merged)
        #expect(result.items.map(\.contentKey) == ["c", "b", "a"])
    }

    @Test func limitEvictsOldestUnpinnedOnly() {
        let items = [item("d", age: 1), item("c", age: 2, pinned: true), item("b", age: 3), item("a", age: 4)]
        let (kept, removed) = HistoryLogic.applyLimit(items, limit: 2)
        #expect(kept.map(\.contentKey) == ["d", "c", "b"])
        #expect(removed.map(\.contentKey) == ["a"])
    }

    @Test func autoClearKeepsPinnedAndRecent() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let day: TimeInterval = 86_400
        let items = [item("new", age: 60), item("old", age: 2 * day), item("oldPinned", age: 30 * day, pinned: true)]
        let one = HistoryLogic.autoClear(items, policy: .oneDay, now: now)
        #expect(one.kept.map(\.contentKey) == ["new", "oldPinned"])
        #expect(one.removed.map(\.contentKey) == ["old"])
        let week = HistoryLogic.autoClear(items, policy: .sevenDays, now: now)
        #expect(week.removed.isEmpty)
        let off = HistoryLogic.autoClear(items, policy: .off, now: now)
        #expect(off.kept.count == 3)
    }

    @Test func clearAndRestore() {
        let items = [item("c", age: 1), item("b", age: 2, pinned: true), item("a", age: 3)]
        let (kept, removed) = HistoryLogic.clearUnpinned(items)
        #expect(kept.map(\.contentKey) == ["b"])
        let restored = HistoryLogic.restore(removed, into: kept)
        #expect(restored.map(\.contentKey) == ["c", "b", "a"])
    }

    @Test func filterRowTapping() {
        #expect(ClipFilter.all.tapping(.links) == .links)
        #expect(ClipFilter.links.tapping(.images) == .images)
        #expect(ClipFilter.images.tapping(.images) == .all)
        #expect(ClipFilter.all.tapping(.all) == .all)
    }

    @Test func searchAndFilter() {
        var shot = item("s", kind: .screenshot, text: nil)
        shot.ocrText = "Invoice total 42"
        shot.filePath = "/Users/x/Documents/Screenshot 2026.png"
        let link = item("l", kind: .link, text: "https://www.apple.com/mac")
        let note = item("n", text: "Café menu")
        #expect(HistoryLogic.matches(shot, query: "invoice", filter: .all))
        #expect(HistoryLogic.matches(shot, query: "invoice", filter: .screenshots))
        #expect(!HistoryLogic.matches(shot, query: "invoice", filter: .images))
        #expect(HistoryLogic.matches(link, query: "apple.com", filter: .links))
        #expect(HistoryLogic.matches(note, query: "cafe", filter: .text))
        #expect(HistoryLogic.matches(shot, query: "screenshot 2026", filter: .all))
        #expect(!HistoryLogic.matches(note, query: "zzz", filter: .all))
    }

    @Test func urlsAndScreenshotNames() {
        #expect(HistoryLogic.isWebURL("https://apple.com/mac?x=1"))
        #expect(HistoryLogic.isWebURL("www.apple.com"))
        #expect(!HistoryLogic.isWebURL("apple dot com"))
        #expect(!HistoryLogic.isWebURL("file:///tmp/a"))
        #expect(HistoryLogic.looksLikeScreenshotName("Screenshot 2026-12-18 at 9.37.00 PM.png"))
        #expect(!HistoryLogic.looksLikeScreenshotName(".Screenshot 2026-12-18 at 9.37.00 PM.png"))
        #expect(!HistoryLogic.looksLikeScreenshotName("holiday.png"))
    }
}

@Suite struct ScreenshotClassifierTests {
    let now = Date(timeIntervalSince1970: 2_000_000)

    @Test func exifMarker() {
        #expect(ScreenshotClassifier.isScreenshot(exifUserComment: "Screenshot", frontmostBundleID: "com.apple.Safari", lastScreenshotToolActivity: nil, now: now))
        #expect(ScreenshotClassifier.isScreenshot(exifUserComment: "Screenshot\0", frontmostBundleID: nil, lastScreenshotToolActivity: nil, now: now))
        #expect(!ScreenshotClassifier.isScreenshot(exifUserComment: "Holiday", frontmostBundleID: nil, lastScreenshotToolActivity: nil, now: now))
    }

    @Test func screenshotToolInFront() {
        #expect(ScreenshotClassifier.isScreenshot(exifUserComment: nil, frontmostBundleID: "com.apple.screencaptureui", lastScreenshotToolActivity: nil, now: now))
        #expect(!ScreenshotClassifier.isScreenshot(exifUserComment: nil, frontmostBundleID: "com.apple.Preview", lastScreenshotToolActivity: nil, now: now))
    }

    @Test func recentToolActivity() {
        #expect(ScreenshotClassifier.isScreenshot(exifUserComment: nil, frontmostBundleID: nil, lastScreenshotToolActivity: now.addingTimeInterval(-3), now: now))
        #expect(!ScreenshotClassifier.isScreenshot(exifUserComment: nil, frontmostBundleID: nil, lastScreenshotToolActivity: now.addingTimeInterval(-60), now: now))
        #expect(!ScreenshotClassifier.isScreenshot(exifUserComment: nil, frontmostBundleID: nil, lastScreenshotToolActivity: nil, now: now))
    }
}

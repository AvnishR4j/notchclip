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

@Suite struct ClipSelectionTests {
    let items = (0..<6).map { ClipItem(kind: $0 % 2 == 0 ? .screenshot : .text, text: "\($0)", contentKey: "\($0)") }
    var order: [UUID] { items.map(\.id) }

    @Test func clickingAddsExactlyThoseCards() {
        var s = ClipSelection()
        s.toggle(order[3]); s.toggle(order[0]); s.toggle(order[5])
        #expect(s.picked(from: items).map(\.text) == ["0", "3", "5"]) // in the order shown, nothing in between
        s.toggle(order[3])
        #expect(s.picked(from: items).map(\.text) == ["0", "5"])
    }

    @Test func shiftClickTakesEverythingInBetween() {
        var s = ClipSelection()
        s.extend(to: order[1], from: nil, in: order) // the first Shift-click picks just that card
        #expect(s.ids == [order[1]])
        s.extend(to: order[4], from: nil, in: order)
        #expect(s.ids == Set(order[1...4]))
        s.toggle(order[2])
        #expect(s.picked(from: items).map(\.text) == ["1", "3", "4"])
    }

    @Test func rangeGrowsAndShrinksFromItsAnchor() {
        var s = ClipSelection()
        s.extend(to: order[2], from: order[1], in: order)
        s.extend(to: order[3], from: order[2], in: order)
        #expect(s.ids == Set(order[1...3]))
        s.extend(to: order[0], from: order[3], in: order)
        #expect(s.ids == Set(order[0...1]))
    }

    @Test func rangeStaysWithinTheFilteredOrder() {
        var s = ClipSelection()
        let shots = items.filter { $0.kind == .screenshot }.map(\.id)
        s.toggle(order[1]) // a text, not in the filtered list
        s.extend(to: shots[2], from: shots[0], in: shots)
        #expect(s.ids == Set(shots))
        s.extend(to: order[1], from: nil, in: shots) // not in view: nothing happens
        #expect(s.ids == Set(shots))
    }

    @Test func selectAllAndClear() {
        var s = ClipSelection()
        s.selectAll(order)
        #expect(s.ids.count == 6)
        s.clear()
        #expect(s.isEmpty && s.anchor == nil)
    }

    @Test func draggingTakesPickedCardsOnlyFromAPickedCard() {
        var s = ClipSelection()
        s.toggle(order[0]); s.toggle(order[1]); s.toggle(order[2])
        #expect(s.dragged(with: items[2], from: items).map(\.text) == ["0", "1", "2"])
        #expect(s.dragged(with: items[4], from: items).map(\.text) == ["4"])
        let shots = items.filter { $0.kind == .screenshot }
        #expect(s.dragged(with: items[2], from: shots).map(\.text) == ["0", "2"]) // hidden cards stay behind
    }

    @Test func exportNames() {
        let name = ExportName.picture(kind: .screenshot, date: Date(timeIntervalSince1970: 0), timeZone: TimeZone(identifier: "UTC")!)
        #expect(name == "Screenshot 1970-01-01 at 00.00.00.png")
        #expect(ExportName.unique(name, taken: []) == name)
        #expect(ExportName.unique(name, taken: [name]) == "Screenshot 1970-01-01 at 00.00.00 2.png")
    }
}

@Suite struct LoginPolicyTests {
    @Test func onByDefault() {
        #expect(LoginPolicy.step(choice: nil, state: .notRegistered, approvalAsked: false) == .register)
        #expect(LoginPolicy.step(choice: nil, state: .notFound, approvalAsked: false) == .register)
        #expect(LoginPolicy.step(choice: nil, state: .enabled, approvalAsked: false) == .nothing)
    }

    @Test func turnedOffInTheAppStaysOff() {
        #expect(LoginPolicy.step(choice: false, state: .notRegistered, approvalAsked: false) == .nothing)
        #expect(LoginPolicy.step(choice: false, state: .enabled, approvalAsked: false) == .unregister)
    }

    @Test func registeredAgainAfterAnUpdate() {
        #expect(LoginPolicy.step(choice: true, state: .notFound, approvalAsked: true) == .register)
    }

    @Test func switchedOffInSystemSettingsIsAskedAboutOnce() {
        #expect(LoginPolicy.step(choice: nil, state: .requiresApproval, approvalAsked: false) == .askForApproval)
        #expect(LoginPolicy.step(choice: nil, state: .requiresApproval, approvalAsked: true) == .nothing)
        #expect(LoginPolicy.step(choice: false, state: .requiresApproval, approvalAsked: true) == .unregister)
    }
}

@Suite struct ClipPrivacyTests {
    @Test(arguments: [
        "org.nspasteboard.ConcealedType",
        "org.nspasteboard.TransientType",
        "org.nspasteboard.AutoGeneratedType",
        "com.agilebits.onepassword",
        "de.petermaurer.TransientPasteboardType",
        "com.typeit4me.clipping",
        "Pasteboard generator type",
    ])
    func everyMarkerIsSkipped(marker: String) {
        #expect(ClipPrivacy.skippedTypes.contains(marker))
        #expect(ClipPrivacy.shouldSkip(types: ["public.utf8-plain-text", marker], sourceBundleID: "com.apple.Notes"))
    }

    @Test(arguments: ["com.apple.Passwords", "com.apple.keychainaccess", "com.apple.Passwords.helper"])
    func passwordAppsAreSkippedWithoutMarkers(bundleID: String) {
        #expect(ClipPrivacy.isBlockedSource(bundleID))
        #expect(ClipPrivacy.shouldSkip(types: ["public.utf8-plain-text"], sourceBundleID: bundleID))
    }

    @Test func ordinaryCopiesAreKept() {
        #expect(!ClipPrivacy.shouldSkip(types: ["public.utf8-plain-text"], sourceBundleID: "com.apple.Notes"))
        #expect(!ClipPrivacy.shouldSkip(types: ["public.png"], sourceBundleID: nil))
        #expect(!ClipPrivacy.isBlockedSource("com.apple.Safari"))
    }

    @Test func purgeRemovesPasswordAppItemsOnly() {
        let secret = ClipItem(kind: .text, sourceBundleID: "com.apple.Passwords", text: "Dummy-1!", isSensitive: true, contentKey: "a")
        let keychain = ClipItem(kind: .text, sourceBundleID: "com.apple.keychainaccess", text: "Dummy-2!", contentKey: "b")
        let note = ClipItem(kind: .text, sourceBundleID: "com.apple.Notes", text: "hello", contentKey: "c")
        let masked = ClipItem(kind: .text, sourceBundleID: "com.apple.Notes", text: "hT7#kq2!Lm", isSensitive: true, contentKey: "d")
        let (kept, removed) = ClipPrivacy.purge([secret, note, keychain, masked])
        #expect(kept.map(\.contentKey) == ["c", "d"])
        #expect(removed.map(\.contentKey) == ["a", "b"])
    }

    @Test func maskedTextIsNeverSearchable() {
        let masked = ClipItem(kind: .text, sourceAppName: "Notes", text: "hT7#kq2!Lm", isSensitive: true, contentKey: "s")
        #expect(!HistoryLogic.matches(masked, query: "kq2", filter: .all))
        #expect(HistoryLogic.matches(masked, query: "Notes", filter: .all))
    }
}

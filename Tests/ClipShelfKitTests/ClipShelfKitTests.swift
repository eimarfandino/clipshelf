import Foundation
import Testing
@testable import ClipShelfKit

@Suite struct PasteboardPrivacyTests {
    @Test func skipsConcealedAndTransient() {
        #expect(PasteboardPrivacy.shouldSkip(types: ["public.utf8-plain-text", "org.nspasteboard.ConcealedType"]))
        #expect(PasteboardPrivacy.shouldSkip(types: ["org.nspasteboard.TransientType"]))
        #expect(PasteboardPrivacy.shouldSkip(types: ["com.agilebits.onepassword"]))
    }

    @Test func keepsOrdinaryCopies() {
        #expect(!PasteboardPrivacy.shouldSkip(types: ["public.utf8-plain-text", "public.png"]))
        #expect(!PasteboardPrivacy.shouldSkip(types: []))
    }
}

@Suite struct ClipTextTests {
    @Test func previewCollapsesWhitespaceAndCuts() {
        #expect(ClipText.preview("  Buy \n  milk\t today ") == "Buy milk today")
        #expect(ClipText.preview(String(repeating: "a", count: 200), maxLength: 10) == "aaaaaaaaaa…")
    }

    @Test func rejectsBlankText() {
        #expect(!ClipText.isWorthKeeping("  \n\t "))
        #expect(!ClipText.isWorthKeeping(""))
        #expect(ClipText.isWorthKeeping("hi"))
        #expect(!ClipText.isWorthKeeping("abcdef", maxLength: 3))
    }

    @Test func fingerprintIsStable() {
        #expect(ClipText.fingerprint(text: "hello") == ClipText.fingerprint(Data("hello".utf8)))
        #expect(ClipText.fingerprint(text: "hello") != ClipText.fingerprint(text: "Hello"))
    }
}

@Suite struct HistoryTrimTests {
    private func entry(_ age: Int, pinned: Bool = false, bytes: Int = 0) -> TrimEntry {
        TrimEntry(id: UUID(), createdAt: Date(timeIntervalSince1970: 1_000_000 - Double(age)), isPinned: pinned, imageBytes: bytes)
    }

    @Test func dropsOldestBeyondItemLimit() {
        let list = (0..<5).map { entry($0) }
        let doomed = HistoryTrim.idsToDelete(list, maxItems: 3, maxImageBytes: .max)
        #expect(Set(doomed) == Set([list[3].id, list[4].id]))
    }

    @Test func pinnedAreNeverDeletedAndDoNotCount() {
        let pinnedOld = entry(100, pinned: true)
        let list = [pinnedOld] + (0..<3).map { entry($0) }
        #expect(HistoryTrim.idsToDelete(list, maxItems: 3, maxImageBytes: .max).isEmpty)
    }

    @Test func dropsOldImagesOverDiskLimit() {
        let list = [entry(0, bytes: 600), entry(1, bytes: 600), entry(2, bytes: 600)]
        let doomed = HistoryTrim.idsToDelete(list, maxItems: 10, maxImageBytes: 1_000)
        #expect(Set(doomed) == Set([list[1].id, list[2].id]))
    }
}

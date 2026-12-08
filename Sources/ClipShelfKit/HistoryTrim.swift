import Foundation

/// One history entry, as far as trimming cares.
public struct TrimEntry: Equatable, Sendable {
    public var id: UUID
    public var createdAt: Date
    public var isPinned: Bool
    /// Disk bytes of the entry's image file; 0 for text.
    public var imageBytes: Int

    public init(id: UUID, createdAt: Date, isPinned: Bool, imageBytes: Int) {
        self.id = id
        self.createdAt = createdAt
        self.isPinned = isPinned
        self.imageBytes = imageBytes
    }
}

/// Decides which entries to delete so the history fits its limits.
/// Pinned entries are never deleted and do not count toward the item limit.
/// The oldest unpinned entries go first.
public enum HistoryTrim {
    public static func idsToDelete(_ entries: [TrimEntry], maxItems: Int, maxImageBytes: Int) -> [UUID] {
        let unpinned = entries.filter { !$0.isPinned }.sorted { $0.createdAt > $1.createdAt }
        let limit = max(maxItems, 0)
        // Item limit: keep the newest `limit`.
        var doomed: [UUID] = unpinned.dropFirst(limit).map(\.id)
        // Disk limit: walk from newest to oldest; every image that pushes the
        // total past the limit goes. Pinned images count but are never dropped.
        var total = entries.filter(\.isPinned).reduce(0) { $0 + $1.imageBytes }
        for entry in unpinned.prefix(limit) where entry.imageBytes > 0 {
            total += entry.imageBytes
            if total > maxImageBytes {
                doomed.append(entry.id)
                total -= entry.imageBytes
            }
        }
        return doomed
    }
}

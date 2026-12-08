import Foundation

/// The rules that let several Macs share one history through plain files,
/// with no server to decide who is right. Every Mac applies the same rules to
/// the same files, so they end up with the same history.
public enum SyncRules {
    /// Files store times in whole milliseconds, so times are compared in whole milliseconds.
    private static func millis(_ date: Date) -> Int64 { Int64((date.timeIntervalSince1970 * 1_000).rounded(.down)) }

    /// The newest change to a clip wins. A tie changes nothing.
    public static func remoteWins(remoteUpdated: Date, localUpdated: Date) -> Bool {
        millis(remoteUpdated) > millis(localUpdated)
    }

    /// This Mac has a newer change than the file shows, so the file needs rewriting.
    public static func localWins(remoteUpdated: Date, localUpdated: Date) -> Bool {
        millis(localUpdated) > millis(remoteUpdated)
    }

    /// A deletion applies unless the clip was changed after it was deleted
    /// (for example copied again or pinned on another Mac): then the clip comes back.
    public static func deletionApplies(deletedAt: Date, localUpdated: Date) -> Bool {
        millis(localUpdated) <= millis(deletedAt)
    }

    /// Two Macs copied the same thing and each made its own clip (same content, different ids).
    /// Both keep the clip with the smaller id, so both end with one clip.
    public static func adoptRemoteIdentity(remote: UUID, local: UUID) -> Bool {
        remote.uuidString < local.uuidString
    }

    /// Deletion markers older than this are cleaned up.
    public static let tombstoneLifetime: TimeInterval = 60 * 24 * 3_600
}

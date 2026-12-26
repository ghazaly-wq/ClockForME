import Foundation

/// Finds links to custom pages that no longer exist.
public enum LinkRepair {
    /// The ids in `linked` (pages that alarms and tasks point to) that are not in `existing`.
    public static func missingPages(linked: [UUID], existing: [UUID]) -> Set<UUID> {
        Set(linked).subtracting(existing)
    }
}

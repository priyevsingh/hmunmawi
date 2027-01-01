import Foundation

/// Studio's list of Shorts: one small JSON row each. The work itself stays in the Shorts' folders.
extension Store {
    public func studioRows() throws -> [String] {
        try db.query("SELECT row FROM studio_shorts ORDER BY updated_at DESC LIMIT 5000").compactMap { $0.string("row") }
    }

    /// An older copy never replaces a newer one. Rows are never deleted.
    public func putStudioRow(id: String, updated: Millis, row: String) throws {
        try db.execute("""
            INSERT INTO studio_shorts (id, updated_at, row) VALUES (?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET updated_at = excluded.updated_at, row = excluded.row WHERE excluded.updated_at >= studio_shorts.updated_at
            """, [.text(id), .integer(updated), .text(row)])
    }
}

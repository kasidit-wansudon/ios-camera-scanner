import Foundation
import ImageIO
import SQLite3

/// Scans kept on the device: a SQLite file and the pictures next to it, in a folder of their own.
///
/// On iOS the folder is encrypted while the phone is locked. Paths are stored relative to the folder, because iOS
/// moves an app to another place with each update.
public actor ScanHistory {
    public enum Kind: String, Sendable { case document, qr, barcode, text }

    public struct Entry: Sendable, Equatable, Identifiable {
        public let id: Int64
        public let kind: Kind
        public let content: String
        public let picture: URL?
        public let confidence: Double?
        public let scannedAt: Date
    }

    private let folder: URL
    private let db: Database

    public init(folder: URL) throws {
        self.folder = folder
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        #if os(iOS)
        // New files take over the protection of their folder.
        try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: folder.path)
        #endif
        db = try Database(folder.appendingPathComponent("scans.sqlite"))
        try db.run("PRAGMA foreign_keys = ON")
        try db.run("""
            CREATE TABLE IF NOT EXISTS scans (
              id INTEGER PRIMARY KEY AUTOINCREMENT, type TEXT NOT NULL, content TEXT NOT NULL,
              image_path TEXT, lines BLOB, confidence REAL, scanned_at REAL NOT NULL)
            """)
        try db.run("""
            CREATE TABLE IF NOT EXISTS scan_exports (
              id INTEGER PRIMARY KEY AUTOINCREMENT, scan_id INTEGER NOT NULL REFERENCES scans(id) ON DELETE CASCADE,
              format TEXT NOT NULL, file_path TEXT NOT NULL, created_at REAL NOT NULL)
            """)
        try Self.sweep(folder, db)
    }

    @discardableResult
    public func add(_ page: ScannedPage, at date: Date = Date()) throws -> Int64 {
        let confidence = page.lines.isEmpty ? nil : page.lines.map { Double($0.confidence) }.reduce(0, +) / Double(page.lines.count)
        let lines = try JSONEncoder().encode(page.lines)
        return try store(page.data(quality: 0.9), "jpeg") { try insert(.document, page.text, $0, lines, confidence, date) }
    }

    @discardableResult
    public func add(_ code: Barcode, at date: Date = Date()) throws -> Int64 {
        try insert(code.symbology == .qr ? .qr : .barcode, code.text, nil, nil, nil, date)
    }

    /// The newest first. `matching` looks for a piece of the text, ignoring the case of A to Z.
    public func entries(_ kind: Kind? = nil, matching text: String = "", limit: Int = 100) throws -> [Entry] {
        let literal = text.replacingOccurrences(of: #"([\\%_])"#, with: #"\\$1"#, options: .regularExpression)
        return try db.run("""
            SELECT id, type, content, image_path, confidence, scanned_at FROM scans
            WHERE (?1 IS NULL OR type = ?1) AND content LIKE ?2 ESCAPE '\\' ORDER BY scanned_at DESC, id DESC LIMIT ?3
            """, kind?.rawValue, "%\(literal)%", max(0, limit)).compactMap { row in
            guard let id = row[0] as? Int64, let kind = (row[1] as? String).flatMap(Kind.init) else { return nil }
            return Entry(id: id, kind: kind, content: row[2] as? String ?? "",
                         picture: (row[3] as? String).map(folder.appendingPathComponent), confidence: row[4] as? Double,
                         scannedAt: Date(timeIntervalSince1970: row[5] as? Double ?? 0))
        }
    }

    /// The page of an entry with the places of its lines. Nil when the entry is gone or was a code.
    public func page(_ id: Int64) throws -> ScannedPage? {
        guard let row = try db.run("SELECT image_path, lines FROM scans WHERE id = ?", id).first,
              let name = row[0] as? String, let lines = row[1] as? Data else { return nil }
        guard let source = CGImageSourceCreateWithURL(folder.appendingPathComponent(name) as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw ScanError.unreadablePicture }
        return ScannedPage(image: image, lines: try JSONDecoder().decode([TextLine].self, from: lines))
    }

    /// Writes an export and remembers it with the scan, so that deleting the scan deletes the export too.
    /// Nil when there is no page with this id.
    public func export(_ id: Int64, as format: ExportFormat) throws -> URL? {
        guard let page = try page(id) else { return nil }
        let data = switch format {
        case .pdf: try pdf(of: [page])
        case .jpeg: try page.data(as: .jpeg)
        case .png: try page.data(as: .png)
        }
        return try store(data, format.rawValue) { name in
            try db.run("INSERT INTO scan_exports (scan_id, format, file_path, created_at) VALUES (?, ?, ?, ?)",
                       id, format.rawValue, name, Date().timeIntervalSince1970)
            return folder.appendingPathComponent(name)
        }
    }

    /// Removes a scan with its picture and its exports.
    public func delete(_ id: Int64) throws {
        let files = try db.locked {   // or another `ScanHistory` could add an export between the two
            let files = try db.run("""
                SELECT image_path FROM scans WHERE id = ?1 AND image_path IS NOT NULL
                UNION ALL SELECT file_path FROM scan_exports WHERE scan_id = ?1
                """, id)
            try db.run("DELETE FROM scans WHERE id = ?", id)
            return files
        }
        for case let name as String in files.map({ $0[0] }) {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }
    }

    private func insert(_ kind: Kind, _ content: String, _ picture: String?, _ lines: Data?,
                        _ confidence: Double?, _ date: Date) throws -> Int64 {
        try db.run("INSERT INTO scans (type, content, image_path, lines, confidence, scanned_at) VALUES (?, ?, ?, ?, ?, ?)",
                   kind.rawValue, content, picture, lines, confidence, date.timeIntervalSince1970)
        return db.lastID
    }

    /// Writes the file and lets `remember` make its row, both while the database is locked: another `ScanHistory` that
    /// opens the same folder at this moment must not take the file for a leftover.
    private func store<T>(_ data: Data, _ type: String, remember: (String) throws -> T) throws -> T {
        let name = "\(UUID().uuidString).\(type)", file = folder.appendingPathComponent(name)
        do {
            return try db.locked {
                #if os(iOS)
                try data.write(to: file, options: [.atomic, .completeFileProtection])
                #else
                try data.write(to: file, options: .atomic)
                #endif
                return try remember(name)
            }
        } catch {
            try? FileManager.default.removeItem(at: file)
            throw error
        }
    }

    /// The file is written before its row and removed after it, so an app that is killed in between leaves a file
    /// that nothing points to. Such files go at the next start.
    private static func sweep(_ folder: URL, _ db: Database) throws {
        try db.locked {
            let known = Set(try db.run("SELECT image_path FROM scans UNION SELECT file_path FROM scan_exports").compactMap { $0[0] as? String })
            for name in try FileManager.default.contentsOfDirectory(atPath: folder.path)
            where ExportFormat.allCases.contains(where: { name.hasSuffix(".\($0.rawValue)") }) && !known.contains(name) {
                try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))   // or at the start after this one
            }
        }
    }
}

/// The few calls of SQLite that are needed here. Values are always bound, never written into the statement.
private final class Database: @unchecked Sendable {   // used by the actor only
    private var handle: OpaquePointer?

    init(_ file: URL) throws {
        guard sqlite3_open(file.path, &handle) == SQLITE_OK else { throw problem }
        sqlite3_busy_timeout(handle, 2000)
    }

    deinit { sqlite3_close(handle) }

    var lastID: Int64 { sqlite3_last_insert_rowid(handle) }
    private var problem: ScanError { .database(String(cString: sqlite3_errmsg(handle))) }

    /// Nobody else can write until `work` is done. When it fails, nothing of it stays in the database.
    func locked<T>(_ work: () throws -> T) throws -> T {
        try run("BEGIN IMMEDIATE")
        do {
            let result = try work()
            try run("COMMIT")
            return result
        } catch {
            _ = try? run("ROLLBACK")
            throw error
        }
    }

    @discardableResult
    func run(_ sql: String, _ values: Any?...) throws -> [[Any?]] {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK else { throw problem }
        defer { sqlite3_finalize(statement) }
        for (index, value) in values.enumerated() {
            let position = Int32(index + 1)
            let result = switch value {
            case let value as String:
                sqlite3_bind_text(statement, position, value, Int32(value.utf8.count), unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            case let value as Data:
                value.withUnsafeBytes {
                    sqlite3_bind_blob(statement, position, $0.baseAddress, Int32($0.count), unsafeBitCast(-1, to: sqlite3_destructor_type.self))
                }
            case let value as Double: sqlite3_bind_double(statement, position, value)
            case let value as Int64: sqlite3_bind_int64(statement, position, value)
            case let value as Int: sqlite3_bind_int64(statement, position, Int64(value))
            default: sqlite3_bind_null(statement, position)
            }
            guard result == SQLITE_OK else { throw problem }
        }
        var rows: [[Any?]] = []
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_DONE: return rows
            case SQLITE_ROW:
                rows.append((0..<sqlite3_column_count(statement)).map { column in
                    switch sqlite3_column_type(statement, column) {
                    case SQLITE_INTEGER: sqlite3_column_int64(statement, column)
                    case SQLITE_FLOAT: sqlite3_column_double(statement, column)
                    case SQLITE_TEXT:
                        String(decoding: UnsafeRawBufferPointer(start: sqlite3_column_text(statement, column),
                                                                count: Int(sqlite3_column_bytes(statement, column))), as: UTF8.self)
                    case SQLITE_BLOB:
                        Data(bytes: sqlite3_column_blob(statement, column), count: Int(sqlite3_column_bytes(statement, column)))
                    default: nil
                    }
                })
            default: throw problem
            }
        }
    }
}

import Foundation
import GRDB

enum ClPlanDatabase {
    static func open() throws -> DatabaseQueue {
        let files = FileManager.default
        let library = try files.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let folder = library.appendingPathComponent("ClPlan", isDirectory: true)
        try files.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        let target = folder.appendingPathComponent("clplan-v3.sqlite3")
        if !files.fileExists(atPath: target.path) {
            let documents = try files.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: false)
            let original = documents.appendingPathComponent("clplan.sqlite3")
            try bootstrap(folder: folder, target: target, original: original, files: files)
        }
        let db = try queue(target)
        try db.read { try validate($0) }
        try db.writeWithoutTransaction { try $0.execute(sql: "PRAGMA journal_mode = WAL") }
        return db
    }

    private static func queue(_ url: URL, readOnly: Bool = false) throws -> DatabaseQueue {
        var configuration = Configuration()
        configuration.foreignKeysEnabled = false
        configuration.readonly = readOnly
        configuration.busyMode = .timeout(5)
        return try DatabaseQueue(path: url.path, configuration: configuration)
    }

    private static func bootstrap(folder: URL, target: URL, original: URL, files: FileManager) throws {
        let temporary = folder.appendingPathComponent(UUID().uuidString + ".sqlite3")
        defer { try? files.removeItem(at: temporary) }
        let staged = try queue(temporary)
        if files.fileExists(atPath: original.path) {
            let source = try queue(original, readOnly: true)
            try source.read { try validate($0, full: true) }
            try source.backup(to: staged)
            try source.read { old in
                try staged.read { copy in
                    try validate(copy, full: true)
                    for table in Table.allCases {
                        let sql = "SELECT * FROM \(table.rawValue) ORDER BY rowid"
                        let oldRows = try Row.fetchCursor(old, sql: sql)
                        let newRows = try Row.fetchCursor(copy, sql: sql)
                        while let row = try oldRows.next() {
                            guard try newRows.next() == row else {
                                throw ClPlanError("数据库副本校验失败（\(table.rawValue)）。")
                            }
                        }
                        guard try newRows.next() == nil else { throw ClPlanError("数据库副本存在额外记录。") }
                    }
                }
            }
            try source.close()
            try staged.writeWithoutTransaction { db in
                try db.execute(sql: "PRAGMA journal_mode = DELETE")
            }
            try staged.close()
            let backupFolder = folder.appendingPathComponent("MigrationBackup", isDirectory: true)
            try files.createDirectory(at: backupFolder, withIntermediateDirectories: true)
            let backup = backupFolder.appendingPathComponent("clplan-v2-\(UUID().uuidString).sqlite3")
            try files.copyItem(at: temporary, to: backup)
        } else {
            guard let resource = Bundle.main.url(forResource: "Schema17", withExtension: "sql") else {
                throw ClPlanError("找不到 ClPlan 数据库结构。")
            }
            let sql = try String(contentsOf: resource, encoding: .utf8)
            try staged.write { db in
                try db.execute(sql: sql)
                try validate(db, full: true)
            }
            try staged.close()
        }
        // Both paths retain a single complete database file before publishing it.
        try files.moveItem(at: temporary, to: target)
    }

    private static func validate(_ db: Database, full: Bool = false) throws {
        guard try Int.fetchOne(db, sql: "PRAGMA user_version") == 17 else {
            throw ClPlanError("数据库版本与 ClPlan V3 不兼容。请先通过 V2 完成数据升级后重试。")
        }
        let tables = Set(try String.fetchAll(db, sql: "SELECT name FROM sqlite_master WHERE type = 'table'"))
        guard Table.allCases.allSatisfy({ tables.contains($0.rawValue) }) else {
            throw ClPlanError("数据库缺少必要的数据表。")
        }
        if full {
            guard try String.fetchAll(db, sql: "PRAGMA quick_check") == ["ok"] else {
                throw ClPlanError("数据库未通过完整性检查。")
            }
            for row in try records(db, .settings) where row["key"] == "plan_workspace_v1" {
                guard let json = row["value"].data(using: .utf8),
                      let parsed = try? JSONSerialization.jsonObject(with: json), parsed is [String: Any] else {
                    throw ClPlanError("计划视图设置无法读取。请在 V2 检查设置后重试。")
                }
            }
        }
    }

    static func records(_ db: Database, _ table: Table, where predicate: String = "1", _ arguments: StatementArguments = []) throws -> [Entry] {
        try Row.fetchAll(db, sql: "SELECT * FROM \(table.rawValue) WHERE \(predicate) ORDER BY \(table.order)", arguments: arguments).map(Entry.init(row:))
    }

    static func entry(_ db: Database, _ table: Table, _ id: String) throws -> Entry? {
        try records(db, table, where: "id = ?", [id]).first
    }

    static func save(_ db: Database, _ table: Table, _ entry: Entry) throws {
        let columns = entry.fields.keys.sorted()
        let columnList = columns.map { "\"\($0)\"" }.joined(separator: ", ")
        let placeholders = columns.map { _ in "?" }.joined(separator: ", ")
        let conflict = table.keys.joined(separator: ", ")
        let changes = columns.filter { !table.keys.contains($0) }.map { "\"\($0)\" = excluded.\"\($0)\"" }.joined(separator: ", ")
        let behavior = changes.isEmpty ? "DO NOTHING" : "DO UPDATE SET \(changes)"
        let arguments = StatementArguments(columns.map { entry.fields[$0] ?? .null })
        try db.execute(sql: "INSERT INTO \(table.rawValue) (\(columnList)) VALUES (\(placeholders)) ON CONFLICT (\(conflict)) \(behavior)", arguments: arguments)
    }

    static func remove(_ db: Database, _ table: Table, where predicate: String, _ arguments: StatementArguments) throws {
        try db.execute(sql: "DELETE FROM \(table.rawValue) WHERE \(predicate)", arguments: arguments)
    }

    static func set(_ db: Database, key: String, value: String) throws {
        try save(db, .settings, Entry(["key": key, "value": value]))
    }
}

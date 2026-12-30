import Foundation
import SQLite3

package struct CompletedReservation: Codable, Identifiable, Equatable, Sendable {
  package enum Reason: String, Codable, Sendable {
    case returned, expired, commandEnded, borrowerExited
  }

  package let id: UUID
  package let owner: String
  package let requester: RequestApp
  package let platform: Platform
  package let deviceName: String
  package let since: Date
  package let endedAt: Date
  package let reason: Reason

  var deviceKey: String { platform.rawValue + "/" + deviceName }

  init(request: Request, lease: Reservation, now: Date, processExited: Bool) {
    id = UUID()
    owner = request.owner
    requester = request.requester
    platform = request.platform
    deviceName = lease.device.name
    since = lease.since
    if let end = lease.expiresAt, end <= now {
      endedAt = end
      reason = .expired
    } else {
      endedAt = max(now, lease.since)
      if request.source == .run {
        reason = .commandEnded
      } else {
        reason = processExited ? .borrowerExited : .returned
      }
    }
  }
}

package struct HistoryQuery: Hashable, Sendable {
  package var requester: RequestApp?
  package var platform: Platform?
  package var page: Int?

  package init(page: Int? = nil) {
    self.page = page
  }
}

package struct HistoryPage: Equatable, Sendable {
  package static let previewCount = 5
  package static let pageSize = 20
  package let records: [CompletedReservation]
  package let total: Int
  package let page: Int
  package var pages: Int { max(1, (total + Self.pageSize - 1) / Self.pageSize) }
}

final class HistoryStore {
  private let database: OpaquePointer

  init(directory: URL) throws {
    var handle: OpaquePointer?
    let path = directory.appendingPathComponent("history.sqlite").path
    let result = sqlite3_open_v2(path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil)
    guard result == SQLITE_OK, let handle else {
      sqlite3_close(handle)
      throw StandError(AppLanguage.current("Couldn’t open reservation history."))
    }
    database = handle
    sqlite3_busy_timeout(handle, 1000)
    try execute(
      """
      CREATE TABLE IF NOT EXISTS completions (
        id TEXT PRIMARY KEY, ended REAL NOT NULL, requester TEXT NOT NULL,
        platform TEXT NOT NULL, record TEXT NOT NULL
      );
      CREATE INDEX IF NOT EXISTS latest ON completions(ended);
      """
    )
  }

  deinit { sqlite3_close(database) }

  private var failure: StandError {
    StandError(
      AppLanguage.current("History database error: \(String(cString: sqlite3_errmsg(database)))")
    )
  }

  private func execute(_ sql: String) throws {
    guard sqlite3_exec(database, sql, nil, nil, nil) == SQLITE_OK else { throw failure }
  }

  private func statement<T>(
    _ sql: String,
    values: [String?],
    _ body: (OpaquePointer) throws -> T
  ) throws -> T {
    var prepared: OpaquePointer?
    guard sqlite3_prepare_v2(database, sql, -1, &prepared, nil) == SQLITE_OK, let prepared else {
      throw failure
    }
    defer { sqlite3_finalize(prepared) }
    let copy = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    for (index, value) in values.enumerated() {
      guard sqlite3_bind_text(prepared, Int32(index + 1), value, -1, copy) == SQLITE_OK else {
        throw failure
      }
    }
    return try body(prepared)
  }

  func append(_ records: [CompletedReservation]) throws {
    try execute("BEGIN IMMEDIATE")
    do {
      let encoder = JSONEncoder()
      for entry in records {
        try statement(
          """
          INSERT INTO completions(id, ended, requester, platform, record)
          VALUES (?, ?, ?, ?, ?) ON CONFLICT(id) DO NOTHING
          """,
          values: [
            entry.id.uuidString, String(entry.endedAt.timeIntervalSinceReferenceDate),
            entry.requester.rawValue, entry.platform.rawValue,
            String(decoding: try encoder.encode(entry), as: UTF8.self),
          ]
        ) { insert in
          guard sqlite3_step(insert) == SQLITE_DONE else { throw failure }
        }
      }
      try execute("COMMIT")
    } catch {
      sqlite3_exec(database, "ROLLBACK", nil, nil, nil)
      throw error
    }
  }

  func lastUse() throws -> [String: Date] {
    try statement(
      """
      SELECT platform || '/' || json_extract(record, '$.deviceName'), max(ended)
      FROM completions GROUP BY 1
      """,
      values: []
    ) { select in
      var result: [String: Date] = [:]
      var status = sqlite3_step(select)
      while status == SQLITE_ROW {
        if let key = sqlite3_column_text(select, 0) {
          result[String(cString: key)] = Date(
            timeIntervalSinceReferenceDate: sqlite3_column_double(select, 1)
          )
        }
        status = sqlite3_step(select)
      }
      guard status == SQLITE_DONE else { throw failure }
      return result
    }
  }

  func read(_ query: HistoryQuery) throws -> HistoryPage {
    let filter = "WHERE (?1 IS NULL OR requester = ?1) AND (?2 IS NULL OR platform = ?2)"
    let values = [query.requester?.rawValue, query.platform?.rawValue]
    return try statement("SELECT count(*) FROM completions \(filter)", values: values) { count in
      guard sqlite3_step(count) == SQLITE_ROW else { throw failure }
      let total = Int(sqlite3_column_int64(count, 0))
      let limit = query.page == nil ? HistoryPage.previewCount : HistoryPage.pageSize
      let page = min(max(1, query.page ?? 1), max(1, (total + limit - 1) / limit))
      return try statement(
        """
        SELECT record FROM completions \(filter)
        ORDER BY ended DESC, rowid DESC LIMIT \(limit) OFFSET \((page - 1) * limit)
        """,
        values: values
      ) { select in
        var records: [CompletedReservation] = []
        let decoder = JSONDecoder()
        while true {
          switch sqlite3_step(select) {
          case SQLITE_ROW:
            guard let text = sqlite3_column_text(select, 0) else { throw failure }
            let data = Data(bytes: text, count: Int(sqlite3_column_bytes(select, 0)))
            records.append(try decoder.decode(CompletedReservation.self, from: data))
          case SQLITE_DONE:
            return HistoryPage(records: records, total: total, page: page)
          default: throw failure
          }
        }
      }
    }
  }
}

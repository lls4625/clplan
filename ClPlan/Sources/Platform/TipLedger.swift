import Foundation

/// All file mutations are serialized here without suspension between read and write.
actor TipLedger {
  struct Entry: Codable, Sendable {
    var productId: String
    var created: Double
    var presentation: String
    var page: String?
    var requestId: String?
    var finished = false
  }
  struct Request: Codable, Sendable {
    var productId: String
    var status: String
    var created: Double?
    var purchaseToken: UUID?
  }
  private struct Document: Codable {
    var version = 1
    var transactions: [String: Entry] = [:]
    var requests: [String: Request] = [:]
  }
  enum Failure: Error { case corrupt, missing }
  private var document: Document?
  private var loadedOnce = false
  private var committedData: Data?
  private var generation = 0

  private func location() throws -> URL {
    let root = try FileManager.default.url(for: .applicationSupportDirectory,
      in: .userDomainMask, appropriateFor: nil, create: true)
    return root.appendingPathComponent("developer-tip-ledger-v1.json")
  }

  private func save(_ next: Document) throws {
    let url = try location()
    if let committedData {
      // Do not overwrite externally removed, truncated or rolled-back records.
      do {
        guard try Data(contentsOf: url) == committedData else { throw Failure.corrupt }
      } catch let error as NSError where error.domain == NSCocoaErrorDomain
        && error.code == NSFileReadNoSuchFileError {
        throw Failure.missing
      }
    }
    let data = try JSONEncoder().encode(next)
    try data.write(to: url, options: .atomic)
    committedData = data
    document = next
    generation += 1
    loadedOnce = true
  }

  func load() throws {
    if document != nil { return }
    let url = try location()
    let data: Data
    do {
      data = try Data(contentsOf: url)
    } catch let error as NSError where error.domain == NSCocoaErrorDomain
      && error.code == NSFileReadNoSuchFileError {
      guard !loadedOnce,
        !UserDefaults.standard.bool(forKey: "developer_tip.ledger_created") else {
        throw Failure.missing
      }
      var migrated = Document()
      for id in UserDefaults.standard.stringArray(
        forKey: "developer_tip.delivered_transaction_ids") ?? [] {
        migrated.transactions[id] = Entry(productId: "", created: 0,
          presentation: "legacyConsumed", page: nil)
      }
      try save(migrated)
      UserDefaults.standard.set(true, forKey: "developer_tip.ledger_created")
      return
    }
    var decoded: Document
    do {
      decoded = try JSONDecoder().decode(Document.self, from: data)
      guard decoded.version == 1,
        decoded.transactions.values.allSatisfy({
          ["pending", "claimed", "legacyConsumed", "suppressed"].contains($0.presentation)
        }) else { throw Failure.corrupt }
    } catch { throw Failure.corrupt }
    // Page sessions and active calls cannot survive a cold start.
    for id in Array(decoded.transactions.keys) { decoded.transactions[id]?.page = nil }
    for id in Array(decoded.requests.keys) where decoded.requests[id]?.status == "purchasing" {
      decoded.requests[id]?.status = "unresolved"
    }
    try save(decoded)
    UserDefaults.standard.set(true, forKey: "developer_tip.ledger_created")
  }

  private func current() throws -> Document {
    try load()
    guard let document else { throw Failure.corrupt }
    return document
  }

  func acceptRequest(_ id: String, product: String, token: UUID) throws -> Bool {
    var next = try current()
    if next.requests[id] != nil { return false }
    next.requests[id] = Request(productId: product, status: "purchasing",
      created: Date().timeIntervalSince1970, purchaseToken: token)
    try save(next)
    return true
  }

  func requestResult(_ id: String, status: String) throws {
    var next = try current()
    if let transaction = next.transactions.values.first(where: { $0.requestId == id }) {
      next.requests[id]?.status = transaction.presentation == "suppressed" ? "unresolved" : "succeeded"
    } else {
      next.requests[id]?.status = status
    }
    try save(next)
  }

  func requestSnapshot() throws -> (Int, [String: Request]) {
    let value = try current()
    return (generation, value.requests)
  }

  func record(_ id: String, product: String, page: String?, revoked: Bool,
              request: String?, purchaseToken: UUID?) throws {
    var next = try current()
    if next.transactions[id] == nil {
      next.transactions[id] = Entry(productId: product,
        created: Date().timeIntervalSince1970,
        presentation: revoked ? "suppressed" : "pending", page: page)
    }
    if revoked { next.transactions[id]?.presentation = "suppressed" }
    let candidates = next.requests.filter {
      purchaseToken != nil && $0.value.purchaseToken == purchaseToken && $0.value.productId == product
    }
    let tokenRequest = candidates.count == 1 ? candidates.first?.key : nil
    let proposedRequest = request ?? tokenRequest
    // Never reassign an already-associated transaction or let one request
    // consume two different transactions, including duplicate update delivery.
    if next.transactions[id]?.requestId == nil, let proposedRequest,
      next.requests[proposedRequest]?.productId == product,
      !next.transactions.contains(where: { $0.key != id && $0.value.requestId == proposedRequest }) {
      next.transactions[id]?.requestId = proposedRequest
    }
    let associatedRequest = next.transactions[id]?.requestId
    if let associatedRequest {
      next.requests[associatedRequest]?.status =
        next.transactions[id]?.presentation == "suppressed" ? "unresolved" : "succeeded"
    }
    // Legacy requests have no token. Do not guess from product/time or rewrite
    // all pending requests when an unrelated transaction arrives.
    try save(next)
  }

  func finishObserved(_ id: String) throws {
    var next = try current()
    next.transactions[id]?.finished = true
    try save(next)
  }

  func pending() throws -> [(String, Entry)] {
    try current().transactions.filter { $0.value.presentation == "pending" }
      .sorted { $0.value.created == $1.value.created
        ? $0.key < $1.key : $0.value.created < $1.value.created }
      .map { ($0.key, $0.value) }
  }

  func claim(_ id: String) throws -> Entry? {
    var next = try current()
    guard let entry = next.transactions[id], entry.presentation == "pending" else { return nil }
    next.transactions[id]?.presentation = "claimed"
    try save(next)
    return entry
  }

  func retirePage(_ page: String) throws {
    var next = try current()
    var changed = false
    for id in Array(next.transactions.keys) where next.transactions[id]?.page == page {
      next.transactions[id]?.page = nil
      changed = true
    }
    if changed { try save(next) }
  }

  // Exercises an actual atomic write before allowing payments again after an I/O error.
  func recover() throws {
    let next = try current()
    try save(next)
  }
}

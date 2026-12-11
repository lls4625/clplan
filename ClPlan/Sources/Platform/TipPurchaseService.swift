import Foundation
import Observation
import StoreKit

@MainActor @Observable
final class TipPurchaseService {
    static let shared = TipPurchaseService()
    static let productIDs = ["small", "medium", "large", "xlarge", "premium", "strong"].map { "vip.ichiki.javalee.clplan.tip.\($0)" }
    var storageError: String?
    var pendingCount = 0
    var ready = false
    @ObservationIgnored private let ledger = TipLedger()
    @ObservationIgnored private var observing = false
    @ObservationIgnored private var inFlight: Set<String> = []

    func observe() async {
        guard !observing else { return }
        observing = true
        defer { observing = false }
        await recover()
        for await update in Transaction.updates {
            if Task.isCancelled { return }
            await observe(update)
        }
    }

    func recover() async {
        do {
            try await ledger.recover()
            ready = true
            storageError = nil
            for await result in Transaction.unfinished { await observe(result) }
            pendingCount = try await ledger.pending().count
        } catch {
            ready = false
            storageError = error.localizedDescription
        }
    }

    func purchase(_ product: Product) async throws -> String? {
        guard ready, Self.productIDs.contains(product.id), product.type == .consumable else {
            throw ClPlanError("App Store 购买记录暂不可用。")
        }
        let token = UUID()
        let request = token.uuidString
        guard try await ledger.acceptRequest(request, product: product.id, token: token) else { return nil }
        do {
            switch try await product.purchase(options: [.appAccountToken(token)]) {
            case .success(.verified(let transaction)):
                try await record(transaction, request: request)
                return nil
            case .success(.unverified(_, let error)):
                try await ledger.requestResult(request, status: "unresolved")
                throw error
            case .pending:
                try await ledger.requestResult(request, status: "pending")
                return "购买等待批准。"
            case .userCancelled:
                try await ledger.requestResult(request, status: "cancelled")
                return nil
            @unknown default:
                try await ledger.requestResult(request, status: "unresolved")
                return "购买状态暂不可用。"
            }
        } catch {
            try? await ledger.requestResult(request, status: "unresolved")
            throw error
        }
    }

    func claimPending() async throws -> Bool {
        guard let next = try await ledger.pending().first else { return false }
        let item = try await ledger.claim(next.0)
        pendingCount = try await ledger.pending().count
        return item != nil
    }

    private func observe(_ result: VerificationResult<Transaction>) async {
        guard case .verified(let transaction) = result, Self.productIDs.contains(transaction.productID), transaction.productType == .consumable else { return }
        do { try await record(transaction) }
        catch { storageError = error.localizedDescription; ready = false }
    }

    private func record(_ transaction: Transaction, request: String? = nil) async throws {
        let id = String(transaction.id)
        guard inFlight.insert(id).inserted else { return }
        defer { inFlight.remove(id) }
        try await ledger.record(id, product: transaction.productID, page: nil, revoked: transaction.revocationDate != nil,
                                request: request, purchaseToken: transaction.appAccountToken)
        await transaction.finish()
        try await ledger.finishObserved(id)
        pendingCount = try await ledger.pending().count
    }
}

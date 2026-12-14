import Foundation
import StoreKit

// MARK: - Product IDs
// Must exactly match the products in App Store Connect (created by scripts/asc_iap.py).
enum LUMENProductID: String, CaseIterable {
    case proMonthly = "ora_pro_monthly_999"   // auto-renewable, 1 month, $9.99, no trial
    case proAnnual  = "ora_pro_annual_5999"   // auto-renewable, 1 year, $59.99, 7-day free trial
    case lifetime   = "ora_lifetime_149"      // non-consumable, $149 founding price

    var tier: SubscriptionTier {
        switch self {
        case .proMonthly, .proAnnual: return .pro
        case .lifetime:               return .lifetime
        }
    }

    var fallbackPrice: String {
        switch self {
        case .proMonthly: return "$9.99"
        case .proAnnual:  return "$59.99"
        case .lifetime:   return "$149"
        }
    }
}

// MARK: - Sandbox proof record (read-only; shown in Plans when not Production)
struct PurchaseProof: Identifiable {
    let id: UInt64              // transaction id
    let productID: String
    let environment: String     // "Sandbox" / "Xcode" / "Production"
    let purchaseDate: Date
    let expirationDate: Date?
    let isTrial: Bool
}

// MARK: - SubscriptionService (StoreKit 2)
// Entitlement comes ONLY from verified StoreKit transactions. There is no
// owner/developer bypass and no client-side unlock.
class SubscriptionService: ObservableObject, @unchecked Sendable {
    static let shared = SubscriptionService()

    @Published var currentTier: SubscriptionTier = .free
    @Published var products: [Product] = []
    @Published var isPurchasing: Bool = false
    @Published var purchaseError: String? = nil
    @Published var isLoadingProducts: Bool = true
    @Published var proofs: [PurchaseProof] = []
    @Published var isEligibleForAnnualTrial: Bool = true

    private var transactionListenerTask: Task<Void, Never>?

    private init() {
        // Clean up the retired owner-bypass flag from older builds.
        UserDefaults.standard.removeObject(forKey: "is_owner_bypass")
        transactionListenerTask = listenForTransactions()
        Task {
            await loadProducts()
            await refreshEntitlements()
        }
    }

    deinit { transactionListenerTask?.cancel() }

    // MARK: - Access guards
    var hasPro: Bool { currentTier != .free }

    /// Live Q&A ("Brioche …") and cross-meeting Ask Brioche are Pro features.
    var canUseOraAI: Bool { hasPro }

    /// Free: 2 meetings per calendar month. Pro/Lifetime: unlimited.
    var canStartMeeting: Bool { hasPro || MeetingQuota.shared.remainingFree > 0 }

    var canTranscribeMore: Bool { canStartMeeting }

    // MARK: - Load Products
    func loadProducts() async {
        DispatchQueue.main.async { self.isLoadingProducts = true }
        do {
            let order = LUMENProductID.allCases.map(\.rawValue)
            let fetched = try await Product.products(for: order)
            let sorted = fetched.sorted { (order.firstIndex(of: $0.id) ?? 99) < (order.firstIndex(of: $1.id) ?? 99) }
            var trialEligible = true
            if let annual = sorted.first(where: { $0.id == LUMENProductID.proAnnual.rawValue }),
               let sub = annual.subscription {
                trialEligible = await sub.isEligibleForIntroOffer
            }
            let eligible = trialEligible
            DispatchQueue.main.async {
                self.products = sorted
                self.isEligibleForAnnualTrial = eligible
                self.isLoadingProducts = false
            }
        } catch {
            DispatchQueue.main.async {
                self.products = []
                self.isLoadingProducts = false
            }
        }
    }

    func product(_ id: LUMENProductID) -> Product? { products.first { $0.id == id.rawValue } }

    // MARK: - Purchase
    func purchase(_ productID: LUMENProductID) async {
        guard !isPurchasing else { return }
        DispatchQueue.main.async { self.isPurchasing = true; self.purchaseError = nil }

        guard let product = product(productID) else {
            DispatchQueue.main.async {
                self.purchaseError = "This plan isn't available yet. Please try again in a moment."
                self.isPurchasing = false
            }
            await loadProducts()
            return
        }

        do {
            let result = try await product.purchase()
            switch result {
            case .success(let verification):
                let transaction = try checkVerified(verification)
                await transaction.finish()
                await refreshEntitlements()
                DispatchQueue.main.async { self.isPurchasing = false }
            case .userCancelled:
                DispatchQueue.main.async { self.isPurchasing = false }
            case .pending:
                DispatchQueue.main.async {
                    self.purchaseError = "Purchase pending approval (Ask to Buy)."
                    self.isPurchasing = false
                }
            @unknown default:
                DispatchQueue.main.async { self.isPurchasing = false }
            }
        } catch {
            DispatchQueue.main.async {
                self.purchaseError = "Purchase failed: \(error.localizedDescription)"
                self.isPurchasing = false
            }
        }
    }

    // MARK: - Restore
    func restorePurchases() async {
        DispatchQueue.main.async { self.isPurchasing = true; self.purchaseError = nil }
        do {
            try await AppStore.sync()
        } catch {
            DispatchQueue.main.async { self.purchaseError = "Restore failed: \(error.localizedDescription)" }
        }
        await refreshEntitlements()
        DispatchQueue.main.async { self.isPurchasing = false }
    }

    // MARK: - Entitlement Refresh (source of truth)
    func refreshEntitlements() async {
        var highest: SubscriptionTier = .free
        var found: [PurchaseProof] = []
        for await result in Transaction.currentEntitlements {
            guard let t = try? checkVerified(result) else { continue }
            guard t.revocationDate == nil else { continue }
            if let exp = t.expirationDate, exp < Date() { continue }
            guard let pid = LUMENProductID(rawValue: t.productID) else { continue }
            highest = max(highest, pid.tier)
            found.append(Self.proof(from: t))
        }
        let tier = highest
        let p = found
        DispatchQueue.main.async {
            self.currentTier = tier
            self.proofs = p
        }
    }

    private static func proof(from t: Transaction) -> PurchaseProof {
        var env = "Unknown"
        if #available(iOS 16.0, *) {
            switch t.environment {
            case .production: env = "Production"
            case .sandbox:    env = "Sandbox"
            case .xcode:      env = "Xcode"
            default:          env = t.environment.rawValue
            }
        }
        var trial = false
        if #available(iOS 17.2, *) {
            trial = t.offer?.type == .introductory
        } else {
            trial = t.offerType == .introductory
        }
        return PurchaseProof(id: t.id, productID: t.productID, environment: env,
                             purchaseDate: t.purchaseDate, expirationDate: t.expirationDate, isTrial: trial)
    }

    /// True when running from TestFlight / Xcode (sandbox receipts), never in App Store builds.
    var isSandboxBuild: Bool {
        Bundle.main.appStoreReceiptURL?.lastPathComponent == "sandboxReceipt"
    }

    // MARK: - Transaction Listener
    private func listenForTransactions() -> Task<Void, Never> {
        Task.detached { [weak self] in
            for await result in Transaction.updates {
                guard let self else { return }
                guard let transaction = try? self.checkVerified(result) else { continue }
                await transaction.finish()
                await self.refreshEntitlements()
            }
        }
    }

    // MARK: - Display Price
    func price(for productID: LUMENProductID) -> String {
        product(productID)?.displayPrice ?? productID.fallbackPrice
    }

    // MARK: - Verification
    private func checkVerified<T>(_ result: VerificationResult<T>) throws -> T {
        switch result {
        case .unverified(_, let error): throw error
        case .verified(let value): return value
        }
    }
}

// MARK: - SubscriptionTier Comparable
extension SubscriptionTier: Comparable {
    private var rank: Int {
        switch self {
        case .free:     return 0
        case .pro:      return 1
        case .lifetime: return 2
        }
    }
    static func < (lhs: SubscriptionTier, rhs: SubscriptionTier) -> Bool { lhs.rank < rhs.rank }
}

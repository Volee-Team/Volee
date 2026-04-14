//
//  SubscriptionManager.swift
//  Volee
//

import StoreKit
import SwiftUI
import Combine

@MainActor
final class SubscriptionManager: ObservableObject {

    // MARK: - Product IDs
    // ⚠️ Must match exactly what you create in App Store Connect
    static let monthlyProductID = "com.volee.pro.monthly"

    // MARK: - Published State
    @Published var isSubscribed: Bool = false
    @Published var product: Product?
    @Published var isPurchasing: Bool = false
    @Published var purchaseError: String?
    @Published var isRestoring: Bool = false

    private var transactionListener: Task<Void, Never>?

    init() {
        // Start listening for transactions immediately
        transactionListener = Task { await listenForTransactions() }

        Task {
            await loadProduct()
            await refreshSubscriptionStatus()
        }
    }

    deinit {
        transactionListener?.cancel()
    }

    // MARK: - Load Product

    func loadProduct() async {
        do {
            let products = try await Product.products(for: [Self.monthlyProductID])
            product = products.first
        } catch {
            #if DEBUG
            print("Failed to load products: \(error)")
            #endif
        }
    }

    // MARK: - Purchase

    func purchase() async {
        guard let product else {
            purchaseError = "Product not available. Please try again."
            return
        }
        isPurchasing = true
        purchaseError = nil
        defer { isPurchasing = false }

        do {
            let result = try await product.purchase()
            switch result {
            case .success(let verification):
                let transaction = try checkVerified(verification)
                await transaction.finish()
                await refreshSubscriptionStatus()
            case .userCancelled:
                break
            case .pending:
                purchaseError = "Purchase is pending approval."
            @unknown default:
                break
            }
        } catch {
            purchaseError = "Purchase failed: \(error.localizedDescription)"
        }
    }

    // MARK: - Restore

    func restore() async {
        isRestoring = true
        purchaseError = nil
        defer { isRestoring = false }

        do {
            try await AppStore.sync()
            await refreshSubscriptionStatus()
        } catch {
            purchaseError = "Restore failed: \(error.localizedDescription)"
        }
    }

    // MARK: - Beta Access (bypasses StoreKit for manual Venmo/Zelle payments)

    func grantBetaAccess() {
        UserDefaults.standard.set(true, forKey: "betaAccessGranted")
        isSubscribed = true
    }

    private var hasBetaAccess: Bool {
        UserDefaults.standard.bool(forKey: "betaAccessGranted")
    }

    // MARK: - Check Status

    func refreshSubscriptionStatus() async {
        // Beta access always wins — never let StoreKit override it
        if hasBetaAccess {
            isSubscribed = true
            return
        }
        var hasActive = false
        for await result in Transaction.currentEntitlements {
            if case .verified(let transaction) = result,
               transaction.productID == Self.monthlyProductID,
               transaction.revocationDate == nil {
                hasActive = true
                break
            }
        }
        isSubscribed = hasActive
    }

    // MARK: - Transaction Listener

    private func listenForTransactions() async {
        for await result in Transaction.updates {
            if case .verified(let transaction) = result {
                await transaction.finish()
                await refreshSubscriptionStatus()
            }
        }
    }

    // MARK: - Helpers

    private func checkVerified<T>(_ result: VerificationResult<T>) throws -> T {
        switch result {
        case .unverified:
            throw StoreError.failedVerification
        case .verified(let value):
            return value
        }
    }

    enum StoreError: Error {
        case failedVerification
    }
}

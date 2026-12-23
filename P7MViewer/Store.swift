import StoreKit
import SwiftUI

extension ViewerModel {
    static let productID = "com.hgsldswk.p7mviewer.pro"

    func refresh() async {
        guard !isolated else { return }
        var found = false
        for await result in StoreKit.Transaction.currentEntitlements {
            if case .verified(let tx) = result, tx.productID == Self.productID,
               tx.revocationDate == nil, !tx.isUpgraded { found = true }
        }
        pro = found
        if found { paywall = false }
    }

    func fetchPrice() async {
        guard !isolated, product == nil else { return }
        product = try? await Product.products(for: [Self.productID]).first
    }

    func purchase() async {
        guard !purchaseBusy else { return }
        purchaseBusy = true
        purchaseMessage = nil
        defer { purchaseBusy = false }
        await fetchPrice()
        guard !isolated, let product else {
            purchaseMessage = tr("Purchase failed. You were not charged.")
            return
        }
        do {
            switch try await product.purchase() {
            case .success(.verified(let tx)) where tx.productID == Self.productID && tx.revocationDate == nil:
                pro = true
                paywall = false
                await tx.finish()
            case .success:
                purchaseMessage = tr("Purchase could not be verified. Try restoring purchases.")
            case .pending:
                purchaseMessage = tr("Purchase pending approval.")
            case .userCancelled: break
            @unknown default:
                purchaseMessage = tr("Purchase could not be verified. Try restoring purchases.")
            }
        } catch StoreKitError.userCancelled {
            return
        } catch is Product.PurchaseError {
            purchaseMessage = tr("Purchase failed. You were not charged.")
        } catch {
            purchaseMessage = tr("Purchase could not be verified. Try restoring purchases.")
        }
    }

    func restorePurchases() async {
        guard !purchaseBusy else { return }
        purchaseBusy = true
        purchaseMessage = nil
        defer { purchaseBusy = false }
        do {
            if !isolated { try await AppStore.sync() }
            await refresh()
            purchaseMessage = pro ? tr("Pro is active") : tr("No previous purchase found.")
        } catch {
            purchaseMessage = tr("Restore failed. Try again.")
        }
    }
}

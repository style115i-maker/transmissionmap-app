import Foundation
import StoreKit

@MainActor
final class Store: ObservableObject {
    static let unlockProductId = "com.happysmilestudio.transmissionmap.unlock"

    @Published var power: PowerData?
    @Published var unlocked = false
    @Published var product: Product?
    @Published var purchaseMessage: String?
    @Published var favorites: Set<String> = []

    private var updatesTask: Task<Void, Never>?

    init() {
        power = PowerData.loadBundled()
        favorites = Set(UserDefaults.standard.stringArray(forKey: "favoriteLines") ?? [])
        updatesTask = Task { [weak self] in
            for await update in Transaction.updates {
                if case .verified(let t) = update {
                    await self?.refreshEntitlement()
                    await t.finish()
                }
            }
        }
        Task {
            await loadProduct()
            await refreshEntitlement()
        }
    }

    func canView(_ vc: VoltageClass) -> Bool { unlocked || vc.free }

    func toggleFavorite(_ line: LineInfo) {
        if favorites.contains(line.id) {
            favorites.remove(line.id)
        } else {
            favorites.insert(line.id)
        }
        UserDefaults.standard.set(Array(favorites), forKey: "favoriteLines")
    }

    // MARK: - StoreKit 2
    func loadProduct() async {
        product = try? await Product.products(for: [Self.unlockProductId]).first
    }

    func refreshEntitlement() async {
        var owned = false
        for await result in Transaction.currentEntitlements {
            if case .verified(let t) = result, t.productID == Self.unlockProductId, t.revocationDate == nil {
                owned = true
            }
        }
        unlocked = owned
    }

    func purchase() async {
        guard let product else {
            purchaseMessage = "商品情報を取得できませんでした。通信環境を確認して、もう一度お試しください。"
            await loadProduct()
            return
        }
        do {
            let result = try await product.purchase()
            switch result {
            case .success(let verification):
                if case .verified(let t) = verification {
                    await refreshEntitlement()
                    await t.finish()
                    purchaseMessage = "全電圧・検索を解放しました。ありがとうございます。"
                } else {
                    purchaseMessage = "購入の確認ができませんでした。"
                }
            case .userCancelled:
                break
            case .pending:
                purchaseMessage = "購入は承認待ちです。完了すると自動で解放されます。"
            @unknown default:
                break
            }
        } catch {
            purchaseMessage = "購入に失敗しました: \(error.localizedDescription)"
        }
    }

    func restore() async {
        do {
            try await AppStore.sync()
            await refreshEntitlement()
            purchaseMessage = unlocked ? "購入を復元しました。" : "復元できる購入が見つかりませんでした。"
        } catch {
            purchaseMessage = "復元に失敗しました: \(error.localizedDescription)"
        }
    }
}

import SwiftUI
import StoreKit

@MainActor final class Membership: ObservableObject {
    static let productID="com.epioneer.waterline.monthly"
    @Published private(set) var active=false

    func refresh() async {
        var entitled=false
        for await result in Transaction.currentEntitlements {
            if case .verified(let transaction)=result, transaction.productID==Self.productID {
                entitled=true
            }
        }
        active=entitled
    }

    func observe() async {
        async let initial:Void=refresh()
        for await result in Transaction.updates {
            guard case .verified(let transaction)=result, transaction.productID==Self.productID else {continue}
            await refresh()
            await transaction.finish()
        }
        await initial
    }
}

struct MembershipOffer:View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var membership:Membership
    @Environment(\.dismiss) private var dismiss
    var body:some View {
        NavigationStack {
            SubscriptionStoreView(productIDs:[Membership.productID]) {
                VStack(spacing:12){
                    TimelineView(.animation(minimumInterval:1.0/30,paused:reduceMotion)){tick in
                        let level=reduceMotion ? 0.62 : 0.58+0.24*sin(tick.date.timeIntervalSinceReferenceDate*1.25)
                        Bottle(fraction:level,editing:true).frame(width:94,height:155)
                    }.accessibilityHidden(true)
                    Text("Keep logging with Waterline").font(.title2.bold())
                    Text("Track drinks with a photo or your bottle’s waterline, and follow your daily progress.")
                        .multilineTextAlignment(.center)
                }.padding().frame(maxWidth:.infinity).background(aqua,in:RoundedRectangle(cornerRadius:22))
            }
            .subscriptionStoreButtonLabel(.multiline)
            .storeButton(.visible,for:.restorePurchases)
            .subscriptionStorePolicyDestination(for:.privacyPolicy){
                ScrollView {Text("Waterline stores your drink journal on this iPhone. Bottle photos are processed on your device. If you enable Apple Health sync, Waterline writes your confirmed drinks to Health. You can turn sync off in Settings. Apple handles your subscription purchases.").padding()}.navigationTitle("Privacy")
            }
            .subscriptionStorePolicyDestination(url:URL(string:"https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!,for:.termsOfService)
            .onInAppPurchaseCompletion { _, result in
                if case .success(.success(.verified(let transaction)))=result {
                    await membership.refresh()
                    await transaction.finish()
                    if membership.active {dismiss()}
                }
            }
            .onChange(of:membership.active){ _,active in if active {dismiss()} }
            .storeButton(.visible,for:.cancellation)
        }
    }
}

import SwiftUI
import StoreKit

// MARK: - PlansView
struct PlansView: View {
    @ObservedObject var subscriptionService = SubscriptionService.shared
    @Environment(\.dismiss) var dismiss
    @State private var selectedTier: SubscriptionTier = .pro
    @State private var billing: LUMENProductID = .proAnnual   // .proMonthly or .proAnnual
    @State private var showRestoreAlert = false
    @State private var restoreMessage = ""

    private let termsURL = URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!
    private let privacyURL = URL(string: "https://github.com/dkgrissom-tech/Dons-notes/blob/master/PRIVACY.md")!

    private var selectedProduct: LUMENProductID? {
        switch selectedTier {
        case .free:     return nil
        case .pro:      return billing
        case .lifetime: return .lifetime
        }
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            gridOverlay

            NavigationView {
                ScrollView {
                    VStack(spacing: 0) {
                        headerSection
                        plansStack
                        purchaseButton
                        restoreButton
                        sandboxProofSection
                        footerNote
                    }
                    .padding(.bottom, 40)
                }
                .background(Color.black)
                .scrollContentBackground(.hidden)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .principal) {
                        Text("UPGRADE")
                            .font(.system(size: 12, weight: .medium, design: .monospaced))
                            .foregroundColor(LM.Colors.cyan)
                            .tracking(4)
                    }
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button("Done") { dismiss() }
                            .font(.system(size: 14, weight: .regular, design: .monospaced))
                            .foregroundColor(LM.Colors.cyan)
                    }
                }
            }
        }
        .alert("Restore Purchases", isPresented: $showRestoreAlert) {
            Button("OK", role: .cancel) { }
        } message: {
            Text(restoreMessage)
        }
        .alert("Purchase Error", isPresented: Binding(
            get: { subscriptionService.purchaseError != nil },
            set: { if !$0 { subscriptionService.purchaseError = nil } }
        )) {
            Button("OK", role: .cancel) { }
        } message: {
            Text(subscriptionService.purchaseError ?? "")
        }
    }

    // MARK: - Grid
    private var gridOverlay: some View {
        GeometryReader { geo in
            let cols = Int(geo.size.width / 44) + 1
            let rows = Int(geo.size.height / 44) + 1
            Canvas { ctx, size in
                let cw = size.width / CGFloat(cols)
                let rh = size.height / CGFloat(rows)
                var path = Path()
                for c in 0...cols {
                    let x = CGFloat(c) * cw
                    path.move(to: CGPoint(x: x, y: 0))
                    path.addLine(to: CGPoint(x: x, y: size.height))
                }
                for r in 0...rows {
                    let y = CGFloat(r) * rh
                    path.move(to: CGPoint(x: 0, y: y))
                    path.addLine(to: CGPoint(x: size.width, y: y))
                }
                ctx.stroke(path, with: .color(LM.Colors.cyan.opacity(0.06)), lineWidth: 0.4)
            }
        }
        .ignoresSafeArea()
    }

    // MARK: - Header
    private var headerSection: some View {
        VStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(LM.Colors.cyan.opacity(0.1))
                    .frame(width: 72, height: 72)
                Circle()
                    .stroke(LM.Colors.cyan.opacity(0.4), lineWidth: 1)
                    .frame(width: 72, height: 72)
                Image(systemName: "bolt.fill")
                    .font(.system(size: 28, weight: .ultraLight))
                    .foregroundColor(LM.Colors.cyan)
                    .shadow(color: LM.Colors.cyan.opacity(0.8), radius: 8)
            }
            .padding(.top, 24)

            Text("BRIOCHE PLANS")
                .font(.system(size: 24, weight: .thin, design: .monospaced))
                .foregroundColor(.white)
                .shadow(color: LM.Colors.cyan.opacity(0.4), radius: 8)

            if !subscriptionService.hasPro {
                let left = MeetingQuota.shared.remainingFree
                Text("\(left) of \(UsageLimits.freeMeetingsPerMonth) free meetings left this month")
                    .font(.system(size: 13, weight: .regular))
                    .foregroundColor(LM.Colors.textSecondary)
            } else {
                Text("You're on \(subscriptionService.currentTier.title)")
                    .font(.system(size: 13, weight: .regular))
                    .foregroundColor(LM.Colors.textSecondary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.bottom, 28)
    }

    // MARK: - Billing toggle (Pro only)
    private var billingToggle: some View {
        HStack(spacing: 8) {
            billingChip(.proMonthly, title: "Monthly", sub: "\(subscriptionService.price(for: .proMonthly))/mo")
            billingChip(.proAnnual, title: "Annual", sub: "\(subscriptionService.price(for: .proAnnual))/yr · 7-day trial")
        }
        .padding(.horizontal, 20)
        .padding(.top, 14)
    }

    private func billingChip(_ id: LUMENProductID, title: String, sub: String) -> some View {
        let on = billing == id
        return Button {
            withAnimation(.spring(response: 0.3)) { billing = id; selectedTier = .pro }
        } label: {
            VStack(spacing: 3) {
                Text(title).font(.system(size: 13, weight: .semibold, design: .monospaced))
                Text(sub).font(.system(size: 10, design: .monospaced)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundColor(on ? .black : LM.Colors.cyan)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(on ? LM.Colors.cyan : LM.Colors.cyan.opacity(0.08))
            .cornerRadius(8)
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(LM.Colors.cyan.opacity(0.4), lineWidth: 1))
        }
        .buttonStyle(PlainButtonStyle())
    }

    // MARK: - Purchase CTA
    private var ctaTitle: String {
        guard let pid = selectedProduct else { return "" }
        let price = subscriptionService.price(for: pid)
        switch pid {
        case .proMonthly:
            return "Subscribe — \(price)/month"
        case .proAnnual:
            return subscriptionService.isEligibleForAnnualTrial
                ? "Start 7-day free trial"
                : "Subscribe — \(price)/year"
        case .lifetime:
            return "Buy Lifetime — \(price)"
        }
    }

    private var ctaDisclosure: String {
        guard let pid = selectedProduct else { return "" }
        let price = subscriptionService.price(for: pid)
        switch pid {
        case .proMonthly:
            return "\(price) per month, billed monthly. Auto-renews until canceled. Cancel anytime in Settings › Apple ID › Subscriptions."
        case .proAnnual:
            return subscriptionService.isEligibleForAnnualTrial
                ? "Free for 7 days, then \(price) per year. Auto-renews until canceled. Cancel at least 24 hours before the trial ends to avoid being charged."
                : "\(price) per year, billed annually. Auto-renews until canceled. Cancel anytime in Settings › Apple ID › Subscriptions."
        case .lifetime:
            return "One-time purchase of \(price). No subscription."
        }
    }

    @ViewBuilder
    private var purchaseButton: some View {
        let isCurrent = subscriptionService.currentTier == selectedTier
        if let pid = selectedProduct, !isCurrent, subscriptionService.currentTier != .lifetime {
            VStack(spacing: 8) {
                Button {
                    Task { await subscriptionService.purchase(pid) }
                } label: {
                    ZStack {
                        if subscriptionService.isPurchasing {
                            ProgressView().tint(.black)
                        } else {
                            Text(ctaTitle)
                                .font(.system(size: 15, weight: .semibold, design: .monospaced))
                                .foregroundColor(.black)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 52)
                    .background(LM.Colors.cyan)
                    .cornerRadius(LM.Radius.lg)
                }
                .disabled(subscriptionService.isPurchasing || subscriptionService.isLoadingProducts)
                .padding(.horizontal, 20)
                .padding(.top, 20)

                Text(ctaDisclosure)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(LM.Colors.textGhost)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
            }
        }
    }

    // MARK: - Restore
    private var restoreButton: some View {
        Button {
            Task {
                await subscriptionService.restorePurchases()
                restoreMessage = subscriptionService.hasPro
                    ? "Restored: \(subscriptionService.currentTier.title)."
                    : "No active purchases found for this Apple ID."
                showRestoreAlert = true
            }
        } label: {
            Text("Restore Purchases")
                .font(.system(size: 12, design: .monospaced))
                .foregroundColor(LM.Colors.textGhost)
                .underline()
        }
        .padding(.top, 12)
    }

    // MARK: - Plans
    private var plansStack: some View {
        VStack(spacing: 14) {
            ForEach(SubscriptionTier.allCases) { tier in
                VStack(spacing: 0) {
                    LUMENPlanCard(
                        tier: tier,
                        priceText: priceText(for: tier),
                        isCurrent: subscriptionService.currentTier == tier,
                        isSelected: selectedTier == tier
                    ) {
                        withAnimation(.spring(response: 0.3)) { selectedTier = tier }
                    }
                    if tier == .pro && selectedTier == .pro { billingToggle }
                }
            }
        }
        .padding(.horizontal, 20)
    }

    private func priceText(for tier: SubscriptionTier) -> String {
        switch tier {
        case .free:     return "$0"
        case .pro:      return "\(subscriptionService.price(for: .proMonthly))/mo"
        case .lifetime: return subscriptionService.price(for: .lifetime)
        }
    }

    // MARK: - Sandbox proof (TestFlight / Xcode only — read-only, unlocks nothing)
    @ViewBuilder
    private var sandboxProofSection: some View {
        if subscriptionService.isSandboxBuild {
            VStack(alignment: .leading, spacing: 6) {
                Text("SANDBOX PROOF")
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundColor(LM.Colors.cyan)
                    .tracking(2)
                Text("Products loaded: \(subscriptionService.products.map(\.id).joined(separator: ", ").isEmpty ? "none" : subscriptionService.products.map(\.id).joined(separator: ", "))")
                Text("Annual trial eligible: \(subscriptionService.isEligibleForAnnualTrial ? "yes" : "no")")
                Text("Entitlement: \(subscriptionService.currentTier.title)")
                ForEach(subscriptionService.proofs) { p in
                    Text("• \(p.productID) · \(p.environment) · txn \(String(p.id))\(p.isTrial ? " · trial" : "")\(p.expirationDate.map { " · exp " + $0.formatted(date: .abbreviated, time: .shortened) } ?? "")")
                }
            }
            .font(.system(size: 10, design: .monospaced))
            .foregroundColor(LM.Colors.textGhost)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(LM.Colors.cyan.opacity(0.05))
            .cornerRadius(8)
            .padding(.horizontal, 20)
            .padding(.top, 20)
        }
    }

    // MARK: - Footer
    private var footerNote: some View {
        VStack(spacing: 8) {
            Text("Payment is charged to your Apple ID. Subscriptions auto-renew unless canceled at least 24 hours before the period ends.")
                .font(.system(size: 10, weight: .regular, design: .monospaced))
                .foregroundColor(LM.Colors.textGhost.opacity(0.7))
                .multilineTextAlignment(.center)
                .padding(.top, 20)
                .padding(.horizontal, 24)
            HStack(spacing: 16) {
                Link("Terms of Use", destination: termsURL)
                Link("Privacy Policy", destination: privacyURL)
            }
            .font(.system(size: 11, design: .monospaced))
            .foregroundColor(LM.Colors.cyan.opacity(0.8))
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Plan Card
struct LUMENPlanCard: View {
    let tier: SubscriptionTier
    let priceText: String
    let isCurrent: Bool
    let isSelected: Bool
    let onTap: () -> Void

    @State private var hovered = false

    private var isHighlighted: Bool { tier.isHighlighted }

    var body: some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 0) {
                // Header row
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            Text(tier.title)
                                .font(.system(size: 18, weight: .semibold, design: .monospaced))
                                .foregroundColor(isHighlighted ? LM.Colors.cyan : .white)

                            if let badge = tier.badge {
                                Text(badge)
                                    .font(.system(size: 8, weight: .bold, design: .monospaced))
                                    .foregroundColor(.black)
                                    .tracking(1)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 3)
                                    .background(LM.Colors.cyan)
                                    .cornerRadius(3)
                            }
                        }

                        if isCurrent {
                            Text("ACTIVE")
                                .font(.system(size: 9, weight: .medium, design: .monospaced))
                                .foregroundColor(LM.Colors.cyan)
                                .tracking(2)
                        }
                    }

                    Spacer()

                    VStack(alignment: .trailing, spacing: 2) {
                        Text(priceText)
                            .font(.system(size: 16, weight: .semibold, design: .monospaced))
                            .foregroundColor(isHighlighted ? LM.Colors.cyan : LM.Colors.textPrimary)

                        if tier == .lifetime {
                            Text("one-time")
                                .font(.system(size: 9, design: .monospaced))
                                .foregroundColor(LM.Colors.textGhost)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 16)

                // Divider
                Rectangle()
                    .fill(isHighlighted ? LM.Colors.cyan.opacity(0.25) : LM.Colors.borderDim)
                    .frame(height: 1)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)

                // Features list
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(tier.features, id: \.self) { feature in
                        HStack(spacing: 10) {
                            Image(systemName: "checkmark")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundColor(LM.Colors.cyan)
                                .frame(width: 14)

                            Text(feature)
                                .font(.system(size: 13, weight: .regular))
                                .foregroundColor(LM.Colors.textSecondary)

                            Spacer()
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 16)

                // CTA
                HStack {
                    Spacer()
                    Text(isCurrent ? "Current Plan" : (tier == .free ? "Included" : (isHighlighted ? "Get Brioche Pro →" : "Select Plan →")))
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                        .foregroundColor(isCurrent ? LM.Colors.textGhost : (isHighlighted ? .black : LM.Colors.cyan))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(
                            Group {
                                if isCurrent {
                                    Color.clear
                                } else if isHighlighted {
                                    LM.Colors.cyan
                                } else {
                                    LM.Colors.cyan.opacity(0.1)
                                }
                            }
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 6)
                                .stroke(isCurrent ? LM.Colors.borderDim : LM.Colors.cyan.opacity(0.4), lineWidth: 1)
                        )
                        .cornerRadius(6)
                    Spacer()
                }
                .padding(.bottom, 16)
            }
            .background(
                ZStack {
                    RoundedRectangle(cornerRadius: LM.Radius.lg)
                        .fill(isHighlighted ? LM.Colors.cyan.opacity(0.06) : LM.Colors.surface)
                    RoundedRectangle(cornerRadius: LM.Radius.lg)
                        .stroke(
                            isHighlighted ? LM.Colors.cyan.opacity(0.5) :
                            isSelected ? LM.Colors.cyan.opacity(0.3) :
                            LM.Colors.borderDim,
                            lineWidth: isHighlighted ? 1.5 : 1
                        )
                }
            )
            .shadow(
                color: isHighlighted ? LM.Colors.cyan.opacity(0.12) : .clear,
                radius: 12, x: 0, y: 4
            )
        }
        .buttonStyle(PlainButtonStyle())
    }
}

#Preview {
    PlansView()
}

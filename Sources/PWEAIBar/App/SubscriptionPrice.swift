import SwiftUI

/// What the reader pays, edited where the figure is used: the trophy page's return is the only
/// thing it changes. It was a section of Settings until 1.8.0, far from the number it moved.
struct SubscriptionPrice: View {
    /// What the button says: the plan and its price, or an invitation when neither is known.
    let title: String
    @ObservedObject var prefs: Prefs
    /// Called once the popover closes with a different price, not for every digit typed.
    var onChange: () -> Void
    @State private var editing = false
    @State private var before = ""

    private var price: String {
        "\(prefs.subscriptionCurrency) \(prefs.subscriptionMonthly) \(prefs.subscriptionMonthlyUSD)"
    }

    var body: some View {
        Button { before = price; editing = true } label: {
            HStack(spacing: Theme.s1) {
                Text(title).font(Theme.sans(12, 500)).foregroundStyle(Theme.hex(Theme.textDark))
                    .multilineTextAlignment(.leading)
                Image(systemName: "pencil").font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Theme.hex(Theme.textDark2))
            }
            .padding(.vertical, 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .help(L("price.help", "Change what you pay each month"))
        .popover(isPresented: $editing, arrowEdge: .bottom) { SubscriptionPriceEditor(prefs: prefs) }
        .onChange(of: editing) { if !$0, price != before { onChange() } }
    }
}

struct SubscriptionPriceEditor: View {
    @ObservedObject var prefs: Prefs

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.s3) {
            Text(L("price.title", "What you pay each month")).font(.headline)
            Picker(L("price.currency", "Currency"), selection: $prefs.subscriptionCurrency) {
                Text(L("currency.usd", "USD")).tag("USD")
                Text(L("currency.aud", "AUD")).tag("AUD")
            }
            .pickerStyle(.segmented).labelsHidden()
            field(prefs.subscriptionCurrency == "AUD" ? L("price.aud", "Price in A$") : L("price.usd", "Price in US$"),
                  $prefs.subscriptionMonthly)
            // The return is worked out in USD whatever is shown. A$150 and US$100 are both the price
            // of Max 5×, and neither is the other times an exchange rate, so this is asked for.
            if prefs.subscriptionCurrency != "USD" {
                field(L("price.inUSD", "Same plan in US$"), $prefs.subscriptionMonthlyUSD)
            }
            Text(L("price.note", "Leave it empty to use the list price of your plan. The return is worked out in US dollars."))
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(width: 280)
        .tint(Theme.accent)
    }

    /// Zero means "unset", so an empty field reads back as the list price rather than as a price of
    /// nothing, which would otherwise render a multiple of infinity.
    private func field(_ label: String, _ value: Binding<Double>) -> some View {
        HStack {
            Text(label)
            Spacer()
            TextField(label, text: Binding(
                get: { value.wrappedValue > 0 ? String(format: "%g", value.wrappedValue) : "" },
                set: { value.wrappedValue = Double($0.trimmingCharacters(in: .whitespaces)) ?? 0 }),
                prompt: Text(L("price.auto", "Automatic")))
                .labelsHidden().textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing)
                .monospacedDigit().frame(width: 96)
        }
    }
}

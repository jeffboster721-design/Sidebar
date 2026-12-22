import SwiftUI

/// Estimated API spending per company.
struct UsageView: View {
    @Environment(AppModel.self) private var model
    @State private var showsAllTime = false

    private var month: String? { showsAllTime ? nil : UsageLedger.month(of: Date()) }

    var body: some View {
        let everyone = model.usage.total(month: month)
        Form {
            Section {
                Picker("Period", selection: $showsAllTime) {
                    Text("This month").tag(false)
                    Text("All time").tag(true)
                }
                .pickerStyle(.segmented)
                VStack(alignment: .leading, spacing: 2) {
                    Text(UsageLedger.dollars(everyone.cost)).font(.largeTitle.bold()).monospacedDigit()
                    Text("Estimated, all companies").font(.subheadline).foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            } footer: {
                if let start = model.usage.startedAt {
                    Text("Counting since \(start.formatted(date: .long, time: .omitted)). Anything before that is not included.")
                } else {
                    Text("Counting starts with your next question. Earlier questions are not included.")
                }
            }

            Section {
                ForEach(ProviderID.allCases) { row($0) }
            } header: {
                Text("By company")
            } footer: {
                if everyone.uncounted > 0 {
                    Text("^[\(everyone.uncounted) request](inflect: true) had no known cost, because it was cut off or its model has no listed price. The real total may be a little higher.")
                }
            }

            Section {
                ForEach(ProviderID.allCases) { provider in
                    Link("\(provider.company) billing", destination: provider.billingPage)
                }
            } header: {
                Text("Exact bills")
            } footer: {
                Text("These figures cover this app only. They come from the usage each company reports and its public prices, checked \(Price.checked). Taxes, discounts and Google's free tier are not included, so the company's own page has the exact amount.")
            }
        }
        .navigationTitle("API costs")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ provider: ProviderID) -> some View {
        let total = model.usage.total(for: provider, month: month)
        return HStack(spacing: 12) {
            Avatar(provider: provider, size: 32)
            VStack(alignment: .leading) {
                Text(provider.name)
                Text("^[\(total.requests) request](inflect: true)").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Text(total.requests > 0 && total.uncounted == total.requests ? "Unknown" : UsageLedger.dollars(total.cost))
                .monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }
}

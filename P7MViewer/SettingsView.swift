import SwiftUI
import StoreKit

struct PaywallView: View {
    @EnvironmentObject private var model: ViewerModel
    private var preview: [OpenedFile] {
        Array((model.pending.isEmpty ? model.files.filter { $0.invoice != nil } : model.pending).prefix(3))
    }

    var body: some View {
        NavigationStack {
            LedgerPage {
                Card(Palette.wine) {
                    HStack {
                        Image(systemName: "doc.on.doc.fill").foregroundStyle(Palette.gold)
                        Text(tr("P7M Viewer") + " " + tr("Pro")).font(.title2.bold())
                    }
                    Text(tr("Single invoices are free to view.")).font(.subheadline)
                    Divider().overlay(Color.white.opacity(0.3))
                    benefit("square.stack.3d.up", tr("Batch import"))
                    benefit("chart.bar.fill", tr("Summary and exports"))
                    benefit("doc.richtext", tr("CSV and PDF exports"))
                    benefit("calendar.badge.checkmark", tr("Payment tracking"))
                }
                .foregroundStyle(.white)
                Card {
                    HStack {
                        Text(tr("One-time purchase")).font(.headline)
                        Spacer()
                        Text(model.product?.displayPrice ?? "US$4.99").font(.title3.bold())
                    }
                    if let message = model.purchaseMessage {
                        Text(message).font(.subheadline).foregroundStyle(Palette.orange)
                            .accessibilityIdentifier("purchase-failed")
                    }
                    PrimaryButton(title: model.purchaseMessage == nil ? tr("Unlock Pro") : tr("Try again"), symbol: "sparkles") {
                        Task { await model.purchase() }
                    }
                    .accessibilityIdentifier("paywall-buy")
                    Button { Task { await model.restorePurchases() } } label: {
                        Text(tr("Restore purchases")).frame(maxWidth: .infinity, minHeight: 44)
                    }.accessibilityIdentifier("paywall-restore")
                    if model.purchaseBusy { ProgressView() }
                }
                .disabled(model.purchaseBusy)
                if !preview.isEmpty {
                    Card {
                        Text(tr("Preview of the first 3 invoices")).font(.headline)
                        ForEach(preview) { file in
                            if let i = file.invoice {
                                Field(file.seller + " · " + i.number, money(i.total, i.currency, model.locale))
                            } else {
                                Text(file.name).font(.subheadline)
                            }
                        }
                    }
                }
            }
            .navigationTitle(tr("Unlock Pro"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(tr("Close")) { model.paywall = false }.accessibilityIdentifier("paywall-close")
                }
            }
        }
        .tint(Palette.orange)
        .task { await model.fetchPrice() }
    }

    private func benefit(_ symbol: String, _ text: String) -> some View {
        HStack {
            Image(systemName: symbol).foregroundStyle(Palette.vanilla).frame(width: 25)
            Text(text).font(.subheadline.weight(.medium))
        }
    }
}

struct SettingsView: View {
    @EnvironmentObject private var model: ViewerModel
    private let regions = ["it_IT", "de_DE", "en_US", "fr_FR", "es_ES", "ja_JP", "zh_CN", "zh_TW"]
    var body: some View {
        LedgerPage {
            Card {
                if model.pro {
                    Label(tr("Pro is active"), systemImage: "checkmark.seal.fill").foregroundStyle(Palette.teal)
                        .accessibilityIdentifier("pro-active")
                } else {
                    PrimaryButton(title: tr("Unlock Pro"), symbol: "sparkles") { model.showPro() }
                        .accessibilityIdentifier("settings-pro")
                }
                Button(tr("Restore purchases")) { Task { await model.restorePurchases() } }
                    .disabled(model.purchaseBusy)
                if model.purchaseBusy { ProgressView() }
                if let message = model.purchaseMessage { Text(message).font(.footnote) }
            }
            Card {
                Picker(tr("Regional format"), selection: $model.region) {
                    Text(tr("Follow system")).tag("")
                    ForEach(regions, id: \.self) { region in
                        Text(Locale.current.localizedString(forIdentifier: region) ?? region).tag(region)
                    }
                }
                .pickerStyle(.menu)
                Text(money(1234.56, "EUR", model.locale)).monospacedDigit().foregroundStyle(.secondary)
            }
            Card {
                Label(tr("How to open invoices"), systemImage: "questionmark.circle").font(.headline)
                Text(tr("From Mail or PEC, share the attachment with P7M Viewer, then open the app. You can also select files in Files."))
                Text(tr("P7M, P7S, XML, PDF and EML")).font(.subheadline.bold())
                Text(tr("Limit per file: 25 MB. Limit per batch: 80 MB.")).font(.footnote)
                Divider()
                Label(tr("Invoices stay on this device."), systemImage: "lock.shield").font(.footnote)
            }
        }
        .navigationTitle(tr("Settings"))
    }
}

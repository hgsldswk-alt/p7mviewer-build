import SwiftUI
import UniformTypeIdentifiers

struct ExportFile: FileDocument {
    static var readableContentTypes: [UTType] { [.pdf, .commaSeparatedText] }
    let name: String
    let type: UTType
    let data: Data

    init(name: String, type: UTType, data: Data) {
        self.name = name
        self.type = type
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        guard let bytes = configuration.file.regularFileContents else { throw CocoaError(.fileReadUnknown) }
        self.init(name: configuration.file.preferredFilename ?? "Invoice", type: configuration.contentType, data: bytes)
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

private struct SaveExport: ViewModifier {
    @Binding var file: ExportFile?
    @EnvironmentObject private var model: ViewerModel
    func body(content: Content) -> some View {
        content.fileExporter(isPresented: Binding(get: { file != nil }, set: { if !$0 { file = nil } }),
                             document: file, contentType: file?.type ?? .pdf, defaultFilename: file?.name) { result in
            file = nil
            if case .failure(let error) = result, (error as? CocoaError)?.code != .userCancelled {
                model.notice = tr("Save failed. Try again.")
            }
        }
    }
}

extension View {
    func saveExport(_ file: Binding<ExportFile?>) -> some View { modifier(SaveExport(file: file)) }
}

struct SummaryView: View {
    var batchOnly = false
    @EnvironmentObject private var model: ViewerModel
    @State private var month = ""
    @State private var export: ExportFile?
    private var scope: [OpenedFile] {
        guard batchOnly else { return model.files }
        let ids = Set(model.batchIDs)
        return model.files.filter { ids.contains($0.id) }
    }
    private var months: [String] {
        let keys = scope.compactMap(\.invoice).filter { invoiceDate($0.date) != nil }.map { String($0.date.prefix(7)) }
        return Set(keys + [yearMonth()]).sorted(by: >)
    }
    private var filtered: [OpenedFile] {
        scope.filter { file in
            guard let i = file.invoice else { return false }
            return month.isEmpty || i.date.hasPrefix(month)
        }
    }

    var body: some View {
        let selection = filtered
        let invoices = selection.compactMap(\.invoice)
        let groups = Dictionary(grouping: invoices, by: \.currency)
        let duplicates = model.duplicates
        LedgerPage {
            HStack {
                Text(tr("Invoices") + " · " + String(selection.count)).font(.headline)
                Spacer()
                Picker(tr("Choose a period"), selection: $month) {
                    Text(tr("All dates")).tag("")
                    ForEach(months, id: \.self) { key in
                        Text(key == yearMonth() ? tr("This month") : key).tag(key)
                    }
                }
                .pickerStyle(.menu).accessibilityIdentifier("period")
            }
            if selection.isEmpty {
                EmptyState(title: month == yearMonth() ? tr("No invoices this month") : tr("No invoices in this period"))
                    .accessibilityElement(children: .combine).accessibilityIdentifier("summary-empty")
                PrimaryButton(title: tr("Import files"), symbol: "doc.badge.plus") { model.importing = true }
            } else {
                if !InvoiceSummary.make(invoices).duplicates.isEmpty {
                    Label(tr("Duplicates are included in totals."), systemImage: "exclamationmark.triangle.fill")
                        .font(.subheadline).padding(12).background(Palette.vanilla, in: RoundedRectangle(cornerRadius: 12))
                }
                if invoices.contains(where: { $0.total == nil || $0.vat == nil || $0.taxable == nil }) {
                    Text(tr("Some amounts are missing. Totals include only available amounts.")).font(.footnote)
                }
                if model.pro {
                    exportButtons(invoices)
                    ForEach(groups.keys.sorted(), id: \.self) { currency in
                        group(groups[currency] ?? [], currency: currency)
                    }
                } else {
                    Card(Palette.wine) {
                        Label(tr("Preview of the first 3 invoices"), systemImage: "lock.fill").font(.headline)
                            .foregroundStyle(.white)
                        PrimaryButton(title: tr("Unlock Pro"), symbol: "sparkles", dark: true) { model.showPro() }
                            .accessibilityIdentifier("summary-pro")
                    }
                    exportButtons(invoices)
                }
                Text(tr("Invoices")).font(.title3.bold())
                LazyVStack(spacing: 10) {
                    ForEach(model.pro ? selection : Array(selection.prefix(3))) { file in
                        InvoiceLink(file: file, duplicate: duplicates.contains(file.duplicateKey))
                    }
                }
            }
        }
        .navigationTitle(tr("Summary"))
    }

    private func exportButtons(_ invoices: [Invoice]) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack { buttons(invoices) }.fixedSize(horizontal: true, vertical: false)
            VStack { buttons(invoices) }
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private func buttons(_ invoices: [Invoice]) -> some View {
        Button {
            guard model.pro else { model.showPro(); return }
            let csv = InvoiceSummary.csv(invoices, locale: model.locale)
            export = ExportFile(name: "Invoices", type: .commaSeparatedText, data: Data(("\u{FEFF}" + csv).utf8))
        } label: {
            Label(tr("Export CSV"), systemImage: model.pro ? "tablecells" : "lock.fill")
        }
        .buttonStyle(.borderedProminent).controlSize(.large).accessibilityIdentifier("summary-csv")
        Button {
            guard model.pro else { model.showPro(); return }
            export = ExportFile(name: "Summary", type: .pdf, data: ReportPDF.summary(invoices, locale: model.locale))
        } label: {
            Label(tr("Export PDF"), systemImage: model.pro ? "doc.richtext" : "lock.fill")
        }
        .buttonStyle(.bordered).controlSize(.large).accessibilityIdentifier("summary-pdf")
    }

    @ViewBuilder private func group(_ invoices: [Invoice], currency: String) -> some View {
        let summary = InvoiceSummary.make(invoices)
        let sellers = summary.bySeller.keys.sorted()
        Card(Palette.wine) {
            Text([tr("Total"), currency].filter { !$0.isEmpty }.joined(separator: " · ")).font(.headline)
            Text(money(invoices.allSatisfy { $0.total == nil } ? nil : summary.total, currency, model.locale))
                .font(.system(.largeTitle, design: .rounded, weight: .bold)).foregroundStyle(Palette.vanilla)
                .accessibilityIdentifier("summary-total")
            Divider().overlay(Color.white.opacity(0.3))
            HStack {
                Text(tr("Taxable"))
                Spacer()
                Text(money(invoices.allSatisfy { $0.taxable == nil } ? nil : summary.taxable, currency, model.locale))
            }
            HStack {
                Text(tr("VAT"))
                Spacer()
                Text(money(invoices.allSatisfy { $0.vat == nil } ? nil : summary.vat, currency, model.locale))
            }
        }
        .foregroundStyle(.white).monospacedDigit()
        RateList(rows: summary.byRate, currency: currency)
        Card {
            Text(tr("By supplier")).font(.headline).accessibilityIdentifier("by-supplier")
            ForEach(sellers, id: \.self) { seller in
                Field(seller, money(summary.bySeller[seller], currency, model.locale))
            }
        }
    }
}

import SwiftUI
import PDFKit
import UniformTypeIdentifiers

struct InvoiceView: View {
    let file: OpenedFile
    @EnvironmentObject private var model: ViewerModel
    @State private var copied = false
    @State private var export: ExportFile?
    private var current: OpenedFile { model.files.first { $0.id == file.id } ?? file }

    var body: some View {
        LedgerPage {
            if let issue = file.issue {
                Card(Palette.vanilla) {
                    Label(file.name, systemImage: "exclamationmark.triangle.fill").bold()
                    Text(issue.message)
                }
            }
            if let i = file.invoice {
                header(i)
                if model.duplicates.contains(file.duplicateKey) {
                    Label(tr("Possible duplicate"), systemImage: "exclamationmark.triangle.fill")
                        .padding(12).background(Palette.vanilla, in: RoundedRectangle(cornerRadius: 12))
                }
                signature
                Card {
                    Field(tr("Seller"), i.sellerName)
                    Field(tr("VAT ID"), i.sellerVAT)
                    Divider()
                    Field(tr("Buyer"), i.buyerName)
                    Field(tr("Number"), i.number)
                    Field(tr("Date"), dateText(i.date, model.locale))
                }
                payment(i)
                lines(i)
                RateList(rows: InvoiceSummary.make([i]).byRate, currency: i.currency)
                Card {
                    Field(tr("Taxable"), money(i.taxable, i.currency, model.locale))
                    Field(tr("VAT"), money(i.vat, i.currency, model.locale))
                    Divider()
                    Field(tr("Total"), money(i.total, i.currency, model.locale)).bold()
                }
                if !i.attachments.isEmpty {
                    Card {
                        Text(tr("Attachments")).font(.headline)
                        ForEach(i.attachments.indices, id: \.self) { index in
                            NavigationLink(value: Page.attachment(file.id, index)) {
                                ActionLabel(title: i.attachments[index].name, symbol: "paperclip")
                            }
                        }
                    }
                }
            } else {
                signature
                if let data = file.pdf {
                    PDFPreview(data: data).frame(minHeight: 520).clipShape(RoundedRectangle(cornerRadius: 12))
                }
            }
            Card {
                if file.invoice != nil {
                    Button {
                        guard model.pro else { model.showPro(); return }
                        export = ExportFile(name: "Invoice", type: .pdf, data: ReportPDF.invoice(current, locale: model.locale))
                    } label: {
                        ActionLabel(title: tr("Export PDF"), symbol: "doc.richtext", locked: !model.pro)
                    }.accessibilityIdentifier("invoice-pdf")
                }
                if file.pdf != nil {
                    NavigationLink(value: Page.attachment(file.id, -1)) {
                        ActionLabel(title: tr("Original PDF"), symbol: "doc")
                    }
                }
                if file.rawXML != nil {
                    NavigationLink(value: Page.source(file.id)) {
                        ActionLabel(title: file.issue == nil ? tr("Original XML") : tr("View source"), symbol: "chevron.left.forwardslash.chevron.right")
                    }.accessibilityIdentifier("show-source")
                }
            }
        }
        .navigationTitle(file.invoice == nil ? file.name : tr("Invoice"))
        .saveExport($export)
    }

    private func header(_ i: Invoice) -> some View {
        Card(Palette.wine) {
            HStack {
                Text(i.formatLabel).font(.caption.bold()).foregroundStyle(Palette.vanilla)
                Spacer()
                if file.sample { Text(tr("Sample")).font(.caption.bold()) }
            }
            Text(file.seller).font(.title3.bold())
            Text(money(i.total, i.currency, model.locale))
                .font(.system(.largeTitle, design: .rounded, weight: .bold))
                .foregroundStyle(Palette.vanilla).accessibilityIdentifier("invoice-total")
            HStack {
                Text(i.number)
                Spacer()
                Text(dateText(i.date, model.locale))
            }.font(.subheadline)
        }
        .foregroundStyle(.white)
    }

    private var signature: some View {
        NavigationLink(value: Page.signature(file.id)) {
            Card {
                HStack {
                    Image(systemName: file.signature?.symbol ?? "doc.text").font(.title2)
                        .foregroundStyle(file.signature?.color ?? Palette.blue)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(file.signature?.statusTitle ?? tr("No CMS signature")).font(.headline)
                        if let s = file.signature {
                            Text([s.signer, s.signedAt?.formatted(date: .abbreviated, time: .shortened) ?? ""]
                                .filter { !$0.isEmpty }.joined(separator: " · ")).font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption.bold())
                }
            }
        }
        .buttonStyle(.plain).accessibilityIdentifier("show-signature")
    }

    private func payment(_ i: Invoice) -> some View {
        Card {
            HStack {
                Text(tr("Payment")).font(.headline)
                Spacer()
                current.dueBadge
            }
            if !i.paymentMethod.isEmpty { Field(tr("Payment method"), i.paymentMethod) }
            Field(tr("Due date"), dateText(i.dueDate, model.locale))
            if !i.iban.isEmpty {
                Field(tr("IBAN"), i.iban)
                Button {
                    UIPasteboard.general.setItems([[UTType.plainText.identifier: i.iban]],
                        options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(120)])
                    copied = true
                } label: {
                    Label(copied ? tr("Copied") : tr("Copy IBAN"), systemImage: copied ? "checkmark" : "doc.on.doc")
                        .frame(minHeight: 40)
                }.accessibilityIdentifier("copy-iban")
            }
            Button { model.togglePaid(file.id) } label: {
                Label(current.paid ? tr("Mark unpaid") : tr("Mark paid"), systemImage: model.pro ? "checkmark.circle" : "lock")
                    .frame(minHeight: 40)
            }
            .disabled(model.busy).accessibilityIdentifier("mark-paid")
        }
    }

    @ViewBuilder private func lines(_ i: Invoice) -> some View {
        if !i.lines.isEmpty {
            Card {
                Text(tr("Lines")).font(.headline)
                ForEach(i.lines.indices, id: \.self) { index in
                    let line = i.lines[index]
                    if index != 0 { Divider() }
                    HStack(alignment: .firstTextBaseline) {
                        Text(line.description.isEmpty ? "—" : line.description)
                        Spacer()
                        Text(money(line.amount, i.currency, model.locale)).monospacedDigit().layoutPriority(1)
                    }
                    HStack {
                        if let q = line.quantity { Text(tr("Quantity") + " · " + q.formatted(.number.locale(model.locale))) }
                        if let r = line.vatRate { Text(tr("VAT") + " · " + r.formatted(.number.locale(model.locale)) + "%") }
                    }.font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
}

extension SignatureInfo {
    var statusTitle: String {
        switch status {
        case .valid: return tr("Signature matches the content")
        case .expired: return tr("Certificate expired")
        case .unverified: return tr("Signature not verified")
        case .invalid: return tr("Signature mismatch")
        }
    }
    var color: Color {
        switch status {
        case .valid: return Palette.teal
        case .expired: return Palette.gold
        default: return Palette.orange
        }
    }
    var symbol: String { status == .valid ? "checkmark.shield.fill" : "exclamationmark.shield.fill" }
}

struct SignatureView: View {
    let file: OpenedFile
    var body: some View {
        LedgerPage {
            if let s = file.signature {
                Card(s.color.opacity(0.13)) {
                    Image(systemName: s.symbol).font(.largeTitle).foregroundStyle(s.color)
                    Text(s.statusTitle).font(.title2.bold()).accessibilityIdentifier("signature-status")
                    if file.sample { Badge(title: tr("Sample"), color: Palette.blue) }
                    if s.status == .expired {
                        Text(tr("The stated signing date was within the certificate’s validity period."))
                    } else if s.status != .valid {
                        Text(tr("Check the original with the sender before relying on it."))
                    }
                }
                Card {
                    Field(tr("Signer"), s.signer).accessibilityElement(children: .combine)
                        .accessibilityLabel(s.signer).accessibilityIdentifier("signature-signer")
                    Field(tr("Signed on"), s.signedAt?.formatted(date: .abbreviated, time: .standard) ?? "")
                    Divider()
                    Field(tr("Issuer"), s.issuer)
                    Field(tr("Valid from"), s.validFrom?.formatted(date: .abbreviated, time: .shortened) ?? "")
                    Field(tr("Valid until"), s.validUntil?.formatted(date: .abbreviated, time: .shortened) ?? "")
                }
                Text(tr("Integrity only. Trust and revocation are not checked.")).font(.footnote)
                Text(tr("Signing time is supplied by the signer.")).font(.footnote).foregroundStyle(.secondary)
            } else {
                Card { Label(tr("No CMS signature"), systemImage: "doc.text") }
            }
        }
        .navigationTitle(tr("Signature"))
    }
}

struct SourceView: View {
    let file: OpenedFile
    var body: some View {
        TextViewer(text: file.rawXML ?? "")
            .navigationTitle(file.issue == nil ? tr("Original XML") : tr("View source"))
            .navigationBarTitleDisplayMode(.inline)
            .accessibilityIdentifier("original-xml")
    }
}

private struct TextViewer: UIViewRepresentable {
    let text: String
    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.isEditable = false
        view.isSelectable = true
        view.textContainerInset = UIEdgeInsets(top: 18, left: 12, bottom: 18, right: 12)
        view.font = UIFontMetrics(forTextStyle: .footnote).scaledFont(for: .monospacedSystemFont(ofSize: 13, weight: .regular))
        view.adjustsFontForContentSizeCategory = true
        view.text = text
        return view
    }
    func updateUIView(_ uiView: UITextView, context: Context) {}
}

private struct PDFPreview: UIViewRepresentable {
    let data: Data
    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.document = PDFDocument(data: data)
        view.autoScales = true
        return view
    }
    func updateUIView(_ uiView: PDFView, context: Context) {}
}

struct AttachmentView: View {
    let file: OpenedFile
    let index: Int
    @State private var sharing = false
    private var attachment: InvoiceAttachment {
        if index < 0 { return InvoiceAttachment(name: "Original.pdf", data: file.pdf ?? Data()) }
        return file.invoice?.attachments[index] ?? InvoiceAttachment(name: "", data: Data())
    }

    var body: some View {
        let item = attachment
        Group {
            if item.data.starts(with: "%PDF-".utf8) {
                PDFPreview(data: item.data)
            } else if let image = UIImage(data: item.data) {
                ScrollView { Image(uiImage: image).resizable().scaledToFit().padding() }
            } else { Text(tr("Preview unavailable")) }
        }
        .navigationTitle(item.name).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button { sharing = true } label: { Image(systemName: "square.and.arrow.up") }
                .accessibilityLabel(tr("Share"))
        }
        .sheet(isPresented: $sharing) { ShareAttachment(item: item) }
    }
}

private struct ShareAttachment: UIViewControllerRepresentable {
    let item: InvoiceAttachment
    func makeUIViewController(context: Context) -> UIActivityViewController {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let url = folder.appendingPathComponent(item.name)
        let activity: UIActivityViewController
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            try item.data.write(to: url, options: .completeFileProtection)
            activity = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        } catch {
            activity = UIActivityViewController(activityItems: [item.data], applicationActivities: nil)
        }
        activity.completionWithItemsHandler = { _, _, _, _ in try? fm.removeItem(at: folder) }
        return activity
    }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

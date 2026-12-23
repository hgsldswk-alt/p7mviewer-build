import SwiftUI
import UniformTypeIdentifiers

@main
struct P7MViewerApp: App {
    @StateObject private var model = ViewerModel()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .tint(Palette.orange)
                .preferredColorScheme(.light)
                .task { await model.start() }
                .onOpenURL { model.open([$0]) }
                .onChange(of: phase) { _, phase in
                    if phase == .active { model.checkInbox() }
                }
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var model: ViewerModel

    private var types: [UTType] {
        let registered = ["com.hgsldswk.p7m", "com.hgsldswk.p7s", "com.hgsldswk.eml",
                          "com.apple.pkcs7-signature", "com.rsa.pkcs-7-signature",
                          "public.email-message", "com.apple.mail.email"].compactMap { UTType($0) }
        return registered + [.xml, .pdf] + InputFile.extensions.compactMap { UTType(filenameExtension: $0) }
    }

    var body: some View {
        NavigationStack(path: $model.path) {
            HomeView()
                .navigationDestination(for: Page.self) { page in
                    switch page {
                    case .summary: SummaryView()
                    case .batchSummary: SummaryView(batchOnly: true)
                    case .settings: SettingsView()
                    case .batch: BatchView()
                    case .detail(let id):
                        if let file = file(id) { InvoiceView(file: file) }
                    case .signature(let id):
                        if let file = file(id) { SignatureView(file: file) }
                    case .source(let id):
                        if let file = file(id) { SourceView(file: file) }
                    case .attachment(let id, let index):
                        if let file = file(id) { AttachmentView(file: file, index: index) }
                    }
                }
        }
        .fileImporter(isPresented: $model.importing, allowedContentTypes: types, allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls): model.open(urls)
            case .failure(let error):
                if (error as? CocoaError)?.code != .userCancelled { model.notice = OpenedFile.Problem.unreadable.message }
            }
        }
        .sheet(isPresented: $model.paywall, onDismiss: model.finishPaywall) { PaywallView() }
        .alert(tr("P7M Viewer"), isPresented: Binding(get: { model.notice != nil },
                                                     set: { if !$0 { model.notice = nil } })) {
            Button(tr("Done")) { model.notice = nil }
        } message: { Text(model.notice ?? "") }
        .overlay {
            if model.busy {
                ProgressView(tr("Importing…")).padding(22).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
            }
        }
    }

    private func file(_ id: UUID) -> OpenedFile? { model.files.first { $0.id == id } }
}

struct HomeView: View {
    @EnvironmentObject private var model: ViewerModel
    @State private var query = ""
    @State private var unpaid = false
    @State private var removing: OpenedFile?

    private var filtered: [OpenedFile] {
        model.files.filter { file in
            (!unpaid || (file.invoice != nil && !file.paid)) &&
            (query.isEmpty || file.searchable.localizedStandardContains(query) ||
             file.invoice.map { money($0.total, $0.currency, model.locale).contains(query) } == true)
        }
    }

    var body: some View {
        LedgerPage {
            if model.files.isEmpty {
                EmptyState(title: tr("Open your first invoice"))
                    .accessibilityElement(children: .combine).accessibilityIdentifier("first-open")
                importButton
                NavigationLink(value: Page.summary) {
                    ActionLabel(title: tr("Summary"), symbol: "chart.bar.xaxis")
                }.accessibilityIdentifier("show-summary")
            } else {
                month
                importButton
                HStack {
                    Text(tr("Recent")).font(.title3.bold())
                    Spacer()
                    Button {
                        unpaid.toggle()
                    } label: {
                        Label(tr("Unpaid"), systemImage: unpaid ? "checkmark.circle.fill" : "circle")
                            .font(.subheadline)
                    }
                }
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField(tr("Search invoices"), text: $query).autocorrectionDisabled()
                        .accessibilityIdentifier("invoice-search")
                    if !query.isEmpty {
                        Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                            .accessibilityLabel(tr("Clear"))
                    }
                }
                .padding(.horizontal, 12).frame(minHeight: 44).background(.white, in: RoundedRectangle(cornerRadius: 12))
                if filtered.isEmpty { Text(tr("No matching invoices")).foregroundStyle(.secondary) }
                let duplicates = model.duplicates
                LazyVStack(spacing: 10) {
                    ForEach(filtered) { file in
                        InvoiceLink(file: file, duplicate: duplicates.contains(file.duplicateKey))
                            .contextMenu {
                                Button(role: .destructive) { removing = file } label: {
                                    Label(tr("Remove from recent"), systemImage: "trash")
                                }
                                .disabled(model.busy)
                            }
                    }
                }
            }
        }
        .navigationTitle(tr("P7M Viewer"))
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                if model.pro {
                    Image(systemName: "checkmark.seal.fill").foregroundStyle(Palette.gold)
                        .accessibilityLabel(tr("Pro"))
                } else {
                    Button { model.showPro() } label: { Label(tr("Pro"), systemImage: "sparkles").labelStyle(.titleAndIcon) }
                        .accessibilityIdentifier("home-pro")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink(value: Page.settings) { Image(systemName: "gearshape") }
                    .accessibilityLabel(tr("Settings")).accessibilityIdentifier("settings")
            }
        }
        .confirmationDialog(tr("Remove from recent"), isPresented: Binding(get: { removing != nil },
             set: { if !$0 { removing = nil } }), presenting: removing) { file in
            Button(tr("Remove from recent"), role: .destructive) { model.remove(file) }
        } message: { file in Text(file.name) }
    }

    private var importButton: some View {
        PrimaryButton(title: tr("Import files"), symbol: "doc.badge.plus") { model.importing = true }
            .disabled(model.busy).accessibilityIdentifier("home.open")
    }

    private var month: some View {
        let items = model.invoices.filter { $0.date.hasPrefix(yearMonth()) }
        let currencies = Dictionary(grouping: items, by: \.currency)
        return NavigationLink(value: Page.summary) {
            Card(Palette.wine) {
                HStack {
                    Text(tr("This month")).font(.headline)
                    Spacer()
                    Image(systemName: "chart.bar.fill").foregroundStyle(Palette.gold)
                }
                if items.isEmpty { Text(tr("No invoices this month")).font(.headline) }
                ForEach(currencies.keys.sorted(), id: \.self) { code in
                    let group = currencies[code] ?? []
                    let total = group.allSatisfy { $0.total == nil } ? nil : InvoiceSummary.make(group).total
                    Text(money(total, code, model.locale)).font(.system(.largeTitle, design: .rounded, weight: .bold))
                        .foregroundStyle(Palette.vanilla).monospacedDigit().minimumScaleFactor(0.65)
                }
                HStack {
                    Text(tr("Invoices") + " · " + String(items.count))
                    Spacer()
                    Text(tr("Summary")).bold()
                    Image(systemName: "arrow.up.right").font(.caption.bold())
                }.font(.subheadline)
            }
            .foregroundStyle(.white)
        }
        .buttonStyle(.plain).accessibilityIdentifier("show-summary")
    }
}

struct InvoiceLink: View {
    let file: OpenedFile
    var duplicate = false
    @EnvironmentObject private var model: ViewerModel
    var body: some View {
        NavigationLink(value: Page.detail(file.id)) {
            Card {
                HStack(alignment: .firstTextBaseline) {
                    Text(file.seller).font(.headline).lineLimit(2)
                    Spacer()
                    if let i = file.invoice {
                        Text(money(i.total, i.currency, model.locale)).font(.headline)
                            .monospacedDigit().layoutPriority(1)
                    }
                }
                if let i = file.invoice {
                    Text([i.number, dateText(i.date, model.locale)].filter { !$0.isEmpty }.joined(separator: "  ·  "))
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                if let issue = file.issue { Text(issue.message).font(.subheadline).foregroundStyle(Palette.orange) }
                HStack {
                    Badge(title: file.title)
                    file.dueBadge
                    if duplicate { Badge(title: tr("Possible duplicate"), color: Palette.gold) }
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.secondary)
                }
            }
            .foregroundStyle(Palette.ink)
        }
        .buttonStyle(.plain).accessibilityIdentifier("invoice-" + (file.invoice?.number ?? file.name))
    }
}

struct BatchView: View {
    @EnvironmentObject private var model: ViewerModel
    var body: some View {
        let ids = Set(model.batchIDs)
        let imported = model.files.filter { ids.contains($0.id) }
        let duplicates = model.duplicates
        LedgerPage {
            if imported.contains(where: { $0.issue != nil }) {
                Label(tr("Some files could not be opened. Only readable invoices are included."), systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(Palette.orange)
            }
            if imported.contains(where: { $0.invoice != nil }) {
                PrimaryButton(title: tr("Summary"), symbol: "chart.bar.xaxis") { model.path.append(.batchSummary) }
            }
            ForEach(imported) { file in
                InvoiceLink(file: file, duplicate: duplicates.contains(file.duplicateKey))
            }
        }
        .navigationTitle(tr("Import results"))
    }
}

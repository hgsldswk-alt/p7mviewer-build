import SwiftUI
import StoreKit

enum Page: Hashable {
    case detail(UUID), signature(UUID), source(UUID), attachment(UUID, Int), summary, batchSummary, settings, batch
}

@MainActor
final class ViewerModel: ObservableObject {
    @Published var path: [Page] = []
    @Published var files: [OpenedFile] = []
    @Published var batchIDs: [UUID] = []
    @Published var importing = false
    @Published var busy = false
    @Published var notice: String?
    @Published var paywall = false
    @Published var pending: [OpenedFile] = []
    @Published var pro = false
    @Published var product: Product?
    @Published var purchaseBusy = false
    @Published var purchaseMessage: String?
    @Published var region: String {
        didSet { if !isolated { UserDefaults.standard.set(region, forKey: "region") } }
    }
    var locale: Locale { region.isEmpty ? .autoupdatingCurrent : Locale(identifier: region) }
    var invoices: [Invoice] { files.compactMap(\.invoice) }
    var duplicates: Set<String> {
        let keys = files.map(\.duplicateKey).filter { !$0.isEmpty }
        return Set(Dictionary(grouping: keys, by: { $0 }).filter { $0.value.count > 1 }.keys)
    }

    let isolated: Bool
    private var ready = false
    private var queued: [[URL]] = []
    private var inbox: [URL] = []
    private var currentInbox: URL?
    private var updates: Task<Void, Never>?

    init() {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        #else
        let args: [String] = []
        #endif
        let sample = args.contains("-sample")
        isolated = args.contains("-ui-testing") || sample
        region = isolated ? (UserDefaults.standard.string(forKey: "AppleLocale") ?? "en_US")
            : (UserDefaults.standard.string(forKey: "region") ?? "")
        if isolated {
            files = sample ? Samples.files() : []
            pro = args.contains("-pro")
        }
    }

    func start() async {
        guard !ready, !busy else { return }
        if !isolated {
            busy = true
            updates = Task { [weak self] in
                for await result in StoreKit.Transaction.updates {
                    guard let self, !Task.isCancelled else { return }
                    if case .verified(let tx) = result, tx.productID == Self.productID {
                        await self.refresh()
                        await tx.finish()
                    }
                }
            }
            let restored = Task.detached(priority: .userInitiated) { try SavedInput.restore() }
            await refresh()
            do {
                let (history, failed) = try await restored.value
                files = history
                if failed { notice = tr("Some local files could not be loaded.") }
            } catch { notice = tr("Some local files could not be loaded.") }
            busy = false
        }
        ready = true
        checkInbox()
        next()
    }

    func checkInbox() {
        guard ready, !isolated, let shares = try? ShareInbox.pending() else { return }
        for url in shares where !inbox.contains(url) && url != currentInbox {
            if let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent),
               (try? SavedInput.committed(id)) == true {
                try? FileManager.default.removeItem(at: url)
            } else { inbox.append(url) }
        }
        next()
    }

    func open(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        queued.append(urls)
        next()
    }

    private func next() {
        guard ready, !busy, !paywall, pending.isEmpty, !queued.isEmpty || !inbox.isEmpty else { return }
        let urls = queued.isEmpty ? [] : queued.removeFirst()
        currentInbox = urls.isEmpty ? inbox.removeFirst() : nil
        let source = currentInbox
        busy = true
        Task {
            do {
                let documents = try await Task.detached(priority: .userInitiated) {
                    if let source {
                        let items = try ShareInbox.read(source)
                        return items.flatMap { DocumentReader.decode($0) }
                    }
                    return DocumentReader.read(urls)
                }.value
                busy = false
                if !pro && documents.count > 1 {
                    pending = documents
                    showPro()
                } else {
                    accept(documents)
                }
            } catch {
                busy = false
                currentInbox = nil
                notice = tr("Could not read the file. Try importing it again.")
                next()
            }
        }
    }

    private func accept(_ incoming: [OpenedFile]) {
        var documents = incoming
        guard !documents.isEmpty else { currentInbox = nil; next(); return }
        busy = true
        let batch = currentInbox.flatMap { UUID(uuidString: $0.deletingPathExtension().lastPathComponent) } ?? UUID()
        for index in documents.indices { documents[index].saved?.batchID = batch }
        files.insert(contentsOf: documents, at: 0)
        batchIDs = documents.map(\.id)
        path = documents.count > 1 ? [.batch] : [.detail(documents[0].id)]
        let share = currentInbox
        let records = isolated ? [] : documents.compactMap(\.saved)
        Task {
            let failed = await Task.detached {
                do {
                    try SavedInput.commit(records)
                    if let share { try FileManager.default.removeItem(at: share) }
                    return false
                } catch { return true }
            }.value
            if failed { notice = tr("Could not save changes on this device.") }
            busy = false
            currentInbox = nil
            next()
        }
    }

    func finishPaywall() {
        let batch = pending
        pending = []
        if !batch.isEmpty && pro { accept(batch) }
        else {
            if let url = currentInbox, !batch.isEmpty { try? FileManager.default.removeItem(at: url) }
            if !batch.isEmpty { currentInbox = nil }
            next()
        }
    }

    func togglePaid(_ id: UUID) {
        guard !busy else { return }
        guard pro else { showPro(); return }
        guard let index = files.firstIndex(where: { $0.id == id }) else { return }
        var changed = files[index]
        changed.paid.toggle()
        changed.saved?.paid = changed.paid
        do {
            if !isolated { try changed.saved?.store() }
            files[index] = changed
        } catch { notice = tr("Could not save changes on this device.") }
    }

    func remove(_ file: OpenedFile) {
        guard !busy else { return }
        do {
            if !isolated { try file.saved?.remove() }
            files.removeAll { $0.id == file.id }
        } catch { notice = tr("Could not save changes on this device.") }
    }

    func showPro() {
        purchaseMessage = nil
        paywall = true
    }
}

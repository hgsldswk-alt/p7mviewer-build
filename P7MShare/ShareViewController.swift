import UIKit
import UniformTypeIdentifiers

final class ShareViewController: UIViewController {
    private let message = UILabel()
    private let finish = UIButton(type: .system)
    private var started = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        message.font = .preferredFont(forTextStyle: .headline)
        message.numberOfLines = 0
        message.textAlignment = .center
        message.text = tr("Importing…")
        finish.configuration = .filled()
        finish.setTitle(tr("Done"), for: .normal)
        finish.addTarget(self, action: #selector(close), for: .touchUpInside)
        finish.isHidden = true
        let stack = UIStackView(arrangedSubviews: [message, finish])
        stack.axis = .vertical
        stack.spacing = 20
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: view.layoutMarginsGuide.leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: view.layoutMarginsGuide.trailingAnchor, constant: -12),
            stack.centerYAnchor.constraint(equalTo: view.centerYAnchor)
        ])
        preferredContentSize = CGSize(width: 340, height: 260)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !started else { return }
        started = true
        let providers = (extensionContext?.inputItems as? [NSExtensionItem] ?? []).flatMap { $0.attachments ?? [] }
        Task {
            do {
                try await ShareInbox.enqueue(providers.count) { index in
                    try await Self.load(providers[index])
                }
                message.text = tr("Saved on this device. Open P7M Viewer to review.")
            } catch {
                message.text = tr("Could not share these files. Try opening one invoice in Files.")
            }
            finish.isHidden = false
        }
    }

    @objc private func close() {
        extensionContext?.completeRequest(returningItems: nil)
    }

    private static func load(_ provider: NSItemProvider) async throws -> InputFile {
        let types = provider.registeredTypeIdentifiers
        let fileURL = UTType.fileURL.identifier
        if types.contains(fileURL), let file = try? await loadURL(provider) {
            return file
        }
        let preferred = types.filter { id in
            guard let ext = UTType(id)?.preferredFilenameExtension else { return false }
            return InputFile.extensions.contains(ext.lowercased())
        }
        let fallback = types.filter { $0 != fileURL && !preferred.contains($0) && UTType($0)?.conforms(to: .data) == true }
        for type in (preferred + fallback).prefix(5) {
            if let file = try? await representation(provider, type: type) { return file }
        }
        throw CocoaError(.fileReadUnknown)
    }

    private static func loadURL(_ provider: NSItemProvider) async throws -> InputFile {
        try await withCheckedThrowingContinuation { continuation in
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { value, error in
                continuation.resume(with: Result {
                    if let error { throw error }
                    let url = (value as? URL) ?? (value as? Data).flatMap { URL(dataRepresentation: $0, relativeTo: nil) }
                    guard let url, InputFile.extensions.contains(url.pathExtension.lowercased()) else {
                        throw CocoaError(.fileReadUnsupportedScheme)
                    }
                    return try InputFile.read(url)
                })
            }
        }
    }

    private static func representation(_ provider: NSItemProvider, type: String) async throws -> InputFile {
        let suggested = provider.suggestedName
        return try await withCheckedThrowingContinuation { continuation in
            provider.loadFileRepresentation(forTypeIdentifier: type) { url, error in
                continuation.resume(with: Result {
                    if let error { throw error }
                    guard let url else { throw CocoaError(.fileReadUnknown) }
                    var name = suggested ?? url.lastPathComponent
                    if !InputFile.extensions.contains((name as NSString).pathExtension.lowercased()) {
                        let options = [UTType(type)?.preferredFilenameExtension ?? "", url.pathExtension]
                        guard let ext = options.first(where: { InputFile.extensions.contains($0.lowercased()) })
                        else { throw CocoaError(.fileReadUnknown) }
                        name += "." + ext
                    }
                    return try InputFile.read(url, name: name)
                })
            }
        }
    }
}

import PanellingoKit
import UIKit
import UniformTypeIdentifiers
import SwiftUI

/// Receives images from any app, downsizes them, and hands them to the app's
/// pipeline through the App Group inbox.
///
/// The extension deliberately does not OCR or translate: it runs under a ~120 MB
/// memory limit and dies if the user swipes away, so its only job is to get the
/// bytes into the shared container atomically. The app drains the queue on its
/// next activation.
final class ShareViewController: UIViewController {
    private let state = ShareState()
    private var hosting: UIHostingController<ShareProgressView>?

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear

        let host = UIHostingController(rootView: ShareProgressView(state: state, onDone: { [weak self] in
            self?.finish()
        }))
        host.view.backgroundColor = .clear
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)
        hosting = host

        Task { await receive() }
    }

    private func receive() async {
        guard let items = extensionContext?.inputItems as? [NSExtensionItem] else {
            state.fail("Nothing was shared.")
            return
        }
        let attachments = items.flatMap { $0.attachments ?? [] }
        guard !attachments.isEmpty else {
            state.fail("Nothing was shared.")
            return
        }

        guard let inbox = AppGroup.inbox else {
            state.fail("The shared container is unavailable. Reinstall Panellingo.")
            return
        }

        var saved = 0
        var skipped = 0
        for attachment in attachments {
            guard attachment.hasItemConformingToTypeIdentifier(UTType.image.identifier) else {
                skipped += 1
                continue
            }
            do {
                let data = try await load(attachment)
                guard let image = UIImage(data: data) else {
                    skipped += 1
                    continue
                }
                guard let png = ImageDownscaler.pngData(from: image) else {
                    skipped += 1
                    continue
                }
                let scaled = ImageDownscaler.downscaled(image)
                // An empty series id means "whatever series the app has active";
                // the app resolves it while draining, so the extension never
                // needs the app's preferences.
                try inbox.enqueue(
                    imageData: png,
                    seriesID: "",
                    width: Int(scaled.size.width),
                    height: Int(scaled.size.height),
                    sourceApp: Bundle.main.bundleIdentifier
                )
                saved += 1
                state.update(saved: saved, skipped: skipped, total: attachments.count)
            } catch {
                skipped += 1
                state.update(saved: saved, skipped: skipped, total: attachments.count)
            }
        }

        if saved == 0 {
            state.fail("No page could be read. Only images are supported.")
        } else {
            state.succeed(saved: saved, skipped: skipped)
        }
    }

    private func load(_ attachment: NSItemProvider) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            attachment.loadItem(forTypeIdentifier: UTType.image.identifier, options: nil) { item, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                if let url = item as? URL {
                    do {
                        continuation.resume(returning: try Data(contentsOf: url))
                    } catch {
                        continuation.resume(throwing: error)
                    }
                    return
                }
                if let data = item as? Data {
                    continuation.resume(returning: data)
                    return
                }
                if let image = item as? UIImage, let data = image.pngData() {
                    continuation.resume(returning: data)
                    return
                }
                continuation.resume(throwing: ShareError.unreadable)
            }
        }
    }

    private func finish() {
        extensionContext?.completeRequest(returningItems: [], completionHandler: nil)
    }
}

enum ShareError: Error, LocalizedError {
    case unreadable

    var errorDescription: String? {
        "That item could not be read as an image."
    }
}

/// Observable state for the small status view.
@MainActor
final class ShareState: ObservableObject {
    enum Phase {
        case working
        case done
        case failed
    }

    @Published private(set) var phase: Phase = .working
    @Published private(set) var message = "Preparing the page…"
    @Published private(set) var saved = 0
    @Published private(set) var skipped = 0
    @Published private(set) var total = 0

    func update(saved: Int, skipped: Int, total: Int) {
        self.saved = saved
        self.skipped = skipped
        self.total = total
        message = "Read \(saved) of \(total) image\(total == 1 ? "" : "s")…"
    }

    func succeed(saved: Int, skipped: Int) {
        phase = .done
        self.saved = saved
        self.skipped = skipped
        if skipped > 0 {
            message = "Saved \(saved) page\(saved == 1 ? "" : "s"). \(skipped) item\(skipped == 1 ? "" : "s") skipped."
        } else {
            message = "Saved \(saved) page\(saved == 1 ? "" : "s"). Open Panellingo to translate."
        }
    }

    func fail(_ text: String) {
        phase = .failed
        message = text
    }
}

struct ShareProgressView: View {
    @ObservedObject var state: ShareState
    var onDone: () -> Void

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                switch state.phase {
                case .working:
                    ProgressView().controlSize(.large)
                case .done:
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 44))
                        .foregroundStyle(.green)
                case .failed:
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 44))
                        .foregroundStyle(.orange)
                }

                Text(state.message)
                    .font(.callout)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)

                Button(action: onDone) {
                    Text(state.phase == .working ? "Add and finish" : "Done")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .padding(.horizontal)
            }
            .padding(.vertical, 28)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle("Panellingo")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

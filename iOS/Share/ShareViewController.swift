import SwiftUI
import UIKit
import UniformTypeIdentifiers
import SimpleCore
import SimpleTranslate

/// "Simple" in the share sheet: translates the shared text on the device and offers Copy.
/// With the App Group entitlement, models come from the app's download; without it (today, see
/// project.yml) the extension keeps its own. A missing pair is downloaded only after the user
/// agrees, exactly as in the app.
///
/// Extension rules: no `UIApplication.shared` (the engine's view lives in this controller's
/// view), and the engine is shut down as soon as the sheet goes away.
final class ShareViewController: UIViewController {

    /// The translation on screen, so leaving the sheet can stop it.
    private var flow: TranslationFlow?

    private lazy var translator = SimpleTranslator(
        defaults: SimpleTranslator.sharedDefaults(),
        hostView: SuperviewHostView { [weak self] in self?.view }
    )

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        view.tintColor = .simpleAccentText   // the app's tint, which an extension does not inherit
        Task { [weak self] in
            let text = await Self.sharedText(from: self?.extensionContext?.inputItems as? [NSExtensionItem] ?? [])
            self?.show(text)
        }
    }

    /// Swiped away or tapped outside: stop the work first, or it would boot the engine again.
    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        flow?.cancel()
        translator.shutdown()
    }

    override func didReceiveMemoryWarning() {
        super.didReceiveMemoryWarning()
        flow?.cancel()
        translator.shutdown()
    }

    private func show(_ text: String?) {
        let content: AnyView
        if let text, text.contains(where: \.isLetter) {
            let flow = TranslationFlow(original: text, translator: translator, device: UIDevice.thisDevice)
            self.flow = flow
            content = AnyView(TranslateView(flow: flow, translator: translator, onReplace: nil, onDone: { [weak self] in self?.finish() }))
        } else {
            content = AnyView(NothingToTranslate { [weak self] in self?.finish() })
        }
        let host = UIHostingController(rootView: content)
        addChild(host)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        host.didMove(toParent: self)
    }

    private func finish() {
        flow?.cancel()
        translator.shutdown()
        extensionContext?.completeRequest(returningItems: nil)
    }

    /// The shared text: a plain-text attachment (a selection shared from Notes, Safari or Mail),
    /// else the item's own text.
    static func sharedText(from items: [NSExtensionItem]) async -> String? {
        for item in items {
            for provider in item.attachments ?? [] where provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
                if let text = try? await provider.loadItem(forTypeIdentifier: UTType.plainText.identifier) as? String, !text.isEmpty {
                    return text
                }
            }
        }
        return items.lazy.compactMap { $0.attributedContentText?.string }.first { !$0.isEmpty }
    }
}

/// Shown when the share carried no words, such as a link or a picture.
private struct NothingToTranslate: View {
    let done: () -> Void

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                TranslationMark(side: 24)
                Text("Share some text to translate it.").font(.headline)
                Text("Select words in Notes, Safari or Mail, then choose Share › Simple.")
                    .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            .padding(24)
            .navigationTitle("Translate")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done", action: done) } }
        }
    }
}

import UIKit
import UniformTypeIdentifiers

final class ShareViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        let label = UILabel()
        label.text = "正在打开 LinkParse…"
        label.textAlignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            label.centerYAnchor.constraint(equalTo: view.centerYAnchor)
        ])
        extractAndOpen()
    }

    private func extractAndOpen() {
        guard let items = extensionContext?.inputItems as? [NSExtensionItem] else { return done() }
        for item in items {
            if let text = item.attributedContentText?.string, let url = firstURL(in: text) {
                return open(url)
            }
            for provider in item.attachments ?? [] {
                if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                    provider.loadItem(forTypeIdentifier: UTType.url.identifier) { [weak self] value, _ in
                        DispatchQueue.main.async {
                            if let u = value as? URL { self?.open(u.absoluteString) } else { self?.done() }
                        }
                    }
                    return
                }
                if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
                    provider.loadItem(forTypeIdentifier: UTType.plainText.identifier) { [weak self] value, _ in
                        DispatchQueue.main.async {
                            if let s = value as? String, let u = self?.firstURL(in: s) { self?.open(u) } else { self?.done() }
                        }
                    }
                    return
                }
            }
        }
        done()
    }

    private func firstURL(in text: String) -> String? {
        if text.hasPrefix("magnet:") { return text }
        let pattern = #"https?://[^\s，。；、）】"']+"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let m = regex.firstMatch(in: text, range: range), let r = Range(m.range, in: text) else { return nil }
        return String(text[r])
    }

    private func open(_ urlString: String) {
        let encoded = urlString.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? urlString
        guard let url = URL(string: "linkparse://parse?u=\(encoded)") else { return done() }
        extensionContext?.open(url) { [weak self] _ in self?.done() }
    }

    private func done() {
        extensionContext?.completeRequest(returningItems: nil)
    }
}

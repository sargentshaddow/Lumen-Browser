import SwiftUI
import WebKit

extension Tab {
    // Sites usually name themselves in a meta tag, so no AI (or credit) is needed
    func saveSiteName() async {
        guard !isPrivate, let host = webView.url?.host() else { return }
        let find = """
        const all = [...document.querySelectorAll('link[rel*="icon"]:not([rel="mask-icon"])')];
        const score = l => (l.rel.includes('apple') ? 1000 : 0) + (parseInt(l.getAttribute('sizes')) || 0);
        return all.sort((a, b) => score(b) - score(a))[0]?.href || '';
        """
        if let link = try? await webView.callAsyncJavaScript(find, contentWorld: .defaultClient) as? String,
           link.hasPrefix("https://") {
            UserDefaults.standard.set(link, forKey: "icon:" + host)
        }
        let js = "return document.querySelector('meta[property=\"og:site_name\"], meta[name=\"application-name\"]')?.content || ''"
        guard let name = try? await webView.callAsyncJavaScript(js, contentWorld: .defaultClient) as? String,
              !name.isEmpty else { return }
        UserDefaults.standard.set(String(name.prefix(30)), forKey: "name:" + host)
    }
}

func siteName(_ url: URL) -> String {
    let host = url.host() ?? ""
    if let saved = UserDefaults.standard.string(forKey: "name:" + host) { return saved }
    let parts = host.split(separator: ".").filter { $0 != "www" }
    return parts.first.map { $0.capitalized } ?? host
}

struct SiteTile: View {
    let url: URL
    let action: () -> Void
    @State private var logo: UIImage?
    @State private var cut: UIImage?
    @State private var name: String?
    @AppStorage("tintIcons") private var tinted = true

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Group {
                    if let logo {
                        Image(uiImage: tinted ? cut ?? logo : logo)
                            .renderingMode(tinted && cut != nil ? .template : .original)
                            .resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 10)).padding(6)
                    }
                    else { letter(String(siteName(url).prefix(1))) }
                }
                .foregroundStyle(.tint).frame(width: 60, height: 60)
                Text(name ?? siteName(url)).font(.caption).lineLimit(1).foregroundStyle(.primary)
            }
        }
        .task(id: url) { logo = await load(); cut = logo.flatMap(cutOut); name = await shortName(url) }
    }

    private func letter(_ text: String) -> some View {
        Text(text).font(.system(size: 40, weight: .bold, design: .rounded))
    }

    // Asks only the site itself for its icon
    private func load() async -> UIImage? {
        guard let host = url.host() else { return nil }
        let declared = UserDefaults.standard.string(forKey: "icon:" + host)
        let guesses = ["apple-touch-icon.png", "favicon.ico"].map { "https://\(host)/\($0)" }
        for address in [declared].compactMap({ $0 }) + guesses {
            if let link = URL(string: address),
               let (data, _) = try? await URLSession.shared.data(from: link),
               let image = UIImage(data: data) { return image }
        }
        return nil
    }

    // Removes the icon's flat background so only the logo shape gets the theme colour
    private func cutOut(_ image: UIImage) -> UIImage? {
        let n = 128
        guard let source = image.cgImage,
              let context = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let raw = context.data else { return nil }
        context.draw(source, in: CGRect(x: 0, y: 0, width: n, height: n))
        let p = raw.bindMemory(to: UInt8.self, capacity: n * n * 4)
        let edge = (3 * n + n / 2) * 4
        let back = (0..<3).map { Int(p[edge + $0]) }
        var kept = 0
        for i in stride(from: 0, to: n * n * 4, by: 4) {
            if p[edge + 3] > 200, (0..<3).reduce(0, { $0 + abs(Int(p[i + $1]) - back[$1]) }) < 60 {
                for c in 0..<4 { p[i + c] = 0 }
            }
            if p[i + 3] > 40 { kept += 1 }
        }
        // A white symbol inside a coloured badge becomes a see-through hole, not a blob
        let opaque = stride(from: 0, to: n * n * 4, by: 4).filter { p[$0 + 3] > 200 }
        let white = opaque.filter { p[$0] > 225 && p[$0 + 1] > 225 && p[$0 + 2] > 225 }
        if white.count > opaque.count / 33 && white.count < opaque.count * 3 / 5 {
            for i in white { for c in 0..<4 { p[i + c] = 0 } }
        }
        guard kept > 200, let result = context.makeImage() else { return nil }
        return UIImage(cgImage: result)
    }
}

// Short names from Gemini's free tier. Only the web address is sent, once per site.
func shortName(_ url: URL) async -> String {
    let defaults = UserDefaults.standard
    guard defaults.bool(forKey: "aiNames"), let host = url.host() else { return siteName(url) }
    if let saved = defaults.string(forKey: "ai:" + host) { return saved }
    let key = Keychain.get("geminiKey")
    guard !key.isEmpty else { return siteName(url) }
    var request = URLRequest(url: URL(string: "https://generativelanguage.googleapis.com/v1beta/models/gemini-3.1-flash-lite:generateContent")!)
    request.httpMethod = "POST"
    request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
    request.setValue("application/json", forHTTPHeaderField: "content-type")
    request.httpBody = try? JSONSerialization.data(withJSONObject: ["contents": [["parts": [["text":
        "What is the common short brand name of the website \(host)? Reply with only the name, at most 2 words."]]]]])
    struct Reply: Decodable {
        struct Part: Decodable { let text: String? }
        struct Content: Decodable { let parts: [Part] }
        struct Candidate: Decodable { let content: Content }
        let candidates: [Candidate]
    }
    guard let (data, _) = try? await URLSession.shared.data(for: request),
          let text = try? JSONDecoder().decode(Reply.self, from: data).candidates.first?.content.parts.first?.text?
            .trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty, text.count <= 25
    else { return siteName(url) }
    defaults.set(text, forKey: "ai:" + host)
    return text
}

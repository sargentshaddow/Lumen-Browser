import SwiftUI

struct Suggestions: View {
    let browser: Browser
    let text: String
    let pick: (String) -> Void
    @State private var searches: [String] = []
    private let popular = ["youtube.com", "google.com", "facebook.com", "instagram.com", "wikipedia.org", "reddit.com",
                           "netflix.com", "amazon.com.au", "github.com", "bunnings.com.au", "bom.gov.au", "ebay.com.au"]

    // Your bookmarks and history first, then well-known sites
    private var site: URL? {
        let t = text.lowercased()
        guard t.count > 1, !t.contains(" ") else { return nil }
        let saved = (browser.bookmarks + browser.frequent + browser.history).map(\.url)
        let known = popular.compactMap { URL(string: "https://www." + $0) }
        return (saved + known).first {
            !isSearch($0) && ($0.host() ?? "").replacingOccurrences(of: "www.", with: "").hasPrefix(t)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let site {
                row("globe", siteName(site) + "  ·  " + (site.host() ?? "")) { pick(site.absoluteString) }.bold()
            }
            ForEach(searches, id: \.self) { s in row("magnifyingglass", s) { pick(s) } }
        }
        .task(id: text) { await load() }
    }

    private func row(_ icon: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading).padding(10)
        }.foregroundStyle(.primary)
    }

    private func load() async {
        // Private tabs never send what you're typing
        guard !browser.current.isPrivate else { searches = []; return }
        try? await Task.sleep(for: .milliseconds(200))
        if Task.isCancelled { return }
        let google = (UserDefaults.standard.string(forKey: "engine") ?? "Google") == "Google"
        var c = URLComponents(string: google ? "https://suggestqueries.google.com/complete/search" : "https://duckduckgo.com/ac/")!
        c.queryItems = [.init(name: google ? "client" : "type", value: google ? "firefox" : "list"), .init(name: "q", value: text)]
        guard let (data, response) = try? await URLSession.shared.data(from: c.url!) else { return }
        // Google doesn't always answer in UTF-8
        let latin = response.textEncodingName?.lowercased() == "iso-8859-1"
        let utf8 = latin ? Data((String(data: data, encoding: .isoLatin1) ?? "").utf8) : data
        if let json = try? JSONSerialization.jsonObject(with: utf8) as? [Any], json.count > 1, let list = json[1] as? [String] {
            searches = Array(list.prefix(4))
        }
    }
}

private let searchHosts = Set(engines.values.compactMap { URL(string: $0 + "x")?.host() } + ["www.google.com.au"])

func isSearch(_ url: URL) -> Bool {
    return searchHosts.contains(url.host() ?? "") && (url.query()?.contains("q=") ?? false)
}

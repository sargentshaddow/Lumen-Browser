import SwiftUI
import WebKit
import UniformTypeIdentifiers

let themeHex: [String: UInt] = ["Clay": 0xd9714f, "Ocean": 0x1e6fd9, "Forest": 0x2e8b57, "Grape": 0x7b4fd6, "Rose": 0xe0527e,
    "Sunset": 0xf07b2c, "Midnight": 0x5661b3, "Gold": 0xc99a14, "Teal": 0x139c9c, "Crimson": 0xc42b3a]
let engines = ["Google": "https://www.google.com/search?udm=14&q=", "DuckDuckGo": "https://duckduckgo.com/?q=",
    "Bing": "https://www.bing.com/search?q=", "Brave": "https://search.brave.com/search?q=", "Ecosia": "https://www.ecosia.org/search?q="]
let downloadsFolder = URL.documentsDirectory.appending(path: "Downloads")

// Sheets don't pick up theme changes on their own, so each one applies this
struct Themed: ViewModifier {
    @AppStorage("theme") private var theme = "Clay"
    @AppStorage("look") private var look = "System"
    func body(content: Content) -> some View {
        content.tint(themes[theme]).preferredColorScheme(look == "Dark" ? .dark : look == "Light" ? .light : nil)
    }
}

struct ThemesView: View {
    @AppStorage("theme") private var theme = "Clay"
    @AppStorage("look") private var look = "System"
    var body: some View {
        Form {
            Picker("Mode", selection: $look) { ForEach(["System", "Light", "Dark"], id: \.self) { Text($0) } }
            Section("Colour and app icon") {
                ForEach(themes.keys.sorted(), id: \.self) { name in
                    Button { theme = name } label: {
                        HStack {
                            Circle().fill(themes[name]!).frame(width: 28, height: 28)
                            Text(name).foregroundStyle(.primary)
                            Spacer()
                            if name == theme { Image(systemName: "checkmark") }
                        }
                    }
                }
            }
        }
        .navigationTitle("Themes")
        .onChange(of: theme) { UIApplication.shared.setAlternateIconName(theme == "Clay" ? nil : theme) }
    }
}

struct DownloadsView: View {
    @State private var files = (try? FileManager.default.contentsOfDirectory(at: downloadsFolder, includingPropertiesForKeys: nil)) ?? []
    var body: some View {
        NavigationStack {
            List {
                if files.isEmpty { Text("No downloads yet").foregroundStyle(.secondary) }
                ForEach(files, id: \.self) { file in ShareLink(file.lastPathComponent, item: file) }
                    .onDelete { set in set.forEach { try? FileManager.default.removeItem(at: files[$0]) }; files.remove(atOffsets: set) }
            }.navigationTitle("Downloads")
        }
    }
}

extension Tab: WKDownloadDelegate {
    func webView(_ w: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        response.canShowMIMEType ? .allow : .download
    }
    func webView(_ w: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) { download.delegate = self }
    func webView(_ w: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) { download.delegate = self }
    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String) async -> URL? {
        try? FileManager.default.createDirectory(at: downloadsFolder, withIntermediateDirectories: true)
        let name = (suggestedFilename as NSString).lastPathComponent
        let file = downloadsFolder.appending(path: name)
        return FileManager.default.fileExists(atPath: file.path) ? downloadsFolder.appending(path: "\(UUID().uuidString.prefix(4))-\(name)") : file
    }
    func downloadDidFinish(_ download: WKDownload) { browser?.message = "Download finished" }
}

extension Browser {
    // Reads the bookmarks .html file that Chrome, Safari and others export
    func importBookmarks(_ url: URL) {
        guard url.startAccessingSecurityScopedResource() else { return }
        defer { url.stopAccessingSecurityScopedResource() }
        guard let html = try? String(contentsOf: url, encoding: .utf8) else { message = "Couldn't read that file."; return }
        var added = 0
        for m in html.matches(of: /(?i)<a\s[^>]*href="(https?:[^"]+)"[^>]*>([^<]*)<\/a>/) {
            guard let link = URL(string: String(m.1).replacingOccurrences(of: "&amp;", with: "&")),
                  !bookmarks.contains(where: { $0.url == link }) else { continue }
            bookmarks.append(Page(title: String(m.2).replacingOccurrences(of: "&amp;", with: "&"), url: link))
            added += 1
        }
        message = "Imported \(added) bookmarks"
    }

    var frequent: [Page] {
        let visits = UserDefaults.standard.dictionary(forKey: "visits") as? [String: Int] ?? [:]
        return Array(history.filter { !isSearch($0.url) }.sorted { visits[$0.url.absoluteString] ?? 0 > visits[$1.url.absoluteString] ?? 0 }.prefix(8))
    }
}

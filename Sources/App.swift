import SwiftUI
import WebKit
import UniformTypeIdentifiers

@main struct LumenApp: App {
    var body: some Scene { WindowGroup { ContentView() } }
}

struct Web: UIViewRepresentable {
    let view: WKWebView
    func makeUIView(context: Context) -> WKWebView { view }
    func updateUIView(_ v: WKWebView, context: Context) {}
}

struct Popup: UIViewControllerRepresentable, Identifiable {
    let id = UUID()
    let controller: UIViewController
    func makeUIViewController(context: Context) -> UIViewController { controller }
    func updateUIViewController(_ c: UIViewController, context: Context) {}
}

struct ContentView: View {
    @State private var browser = Browser()
    @State private var text = ""
    @State private var sheet: String?
    @State private var popup: Popup?
    @State private var importing = false
    @State private var askKey = false
    @AppStorage("apiKey") private var key = ""
    @FocusState private var typing: Bool

    private var query: String? {
        guard let url = browser.current.url, url.host()?.contains("google.") == true, url.path == "/search"
        else { return nil }
        return URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "q" }?.value
    }

    var body: some View {
        VStack(spacing: 0) {
            if let query { ClaudeCard(query: query).id(query) }
            Web(view: browser.current.webView).id(browser.current.id)
            VStack {
                TextField(browser.current.isPrivate ? "Private search" : "Search or enter address", text: $text)
                    .textFieldStyle(.roundedBorder).keyboardType(.webSearch)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .focused($typing).onSubmit { browser.go(text) }
                HStack {
                    button("chevron.left") { browser.current.webView.goBack() }
                    button("chevron.right") { browser.current.webView.goForward() }
                    button("arrow.clockwise") { browser.current.webView.reload() }
                    button("square.on.square") { sheet = "Tabs" }
                    menu
                }
            }.padding(8)
        }
        .onChange(of: browser.current.url) { if !typing { text = browser.current.url?.absoluteString ?? "" } }
        .onChange(of: browser.current.id) { text = browser.current.url?.absoluteString ?? "" }
        .sheet(item: Binding(get: { sheet.map { Name(id: $0) } }, set: { sheet = $0?.id })) { list($0.id) }
        .sheet(item: $popup) { $0 }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.zip, UTType(filenameExtension: "crx")!]) { result in
            guard let url = try? result.get(), url.startAccessingSecurityScopedResource() else { return }
            defer { url.stopAccessingSecurityScopedResource() }
            guard let data = try? Data(contentsOf: url) else { return }
            Task { await browser.install(data, name: url.deletingPathExtension().lastPathComponent) }
        }
        .alert("Claude API key", isPresented: $askKey) { SecureField("sk-ant-...", text: $key); Button("Done") {} }
        .alert(browser.message ?? "", isPresented: Binding(get: { browser.message != nil }, set: { _ in browser.message = nil })) {}
    }

    struct Name: Identifiable { let id: String }

    private func button(_ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: icon).frame(maxWidth: .infinity, minHeight: 32) }
    }

    private var menu: some View {
        Menu {
            Button("New private tab") { browser.newTab(isPrivate: true) }
            Button("Add bookmark") {
                if let url = browser.current.url { browser.bookmarks.append(Page(title: browser.current.title, url: url)) }
            }
            Button("Bookmarks") { sheet = "Bookmarks" }
            Button("History") { sheet = "History" }
            Button("Find on page") { browser.current.webView.findInteraction?.presentFindNavigator(showingReplace: false) }
            if let url = browser.current.url { ShareLink("Share", item: url) }
            Button("Desktop / mobile site") {
                let prefs = browser.current.webView.configuration.defaultWebpagePreferences!
                prefs.preferredContentMode = prefs.preferredContentMode == .desktop ? .mobile : .desktop
                browser.current.webView.reload()
            }
            if let id = browser.storeID { Button("Install this extension") { Task { await browser.installFromStore(id) } } }
            Button("Chrome Web Store") { browser.go("https://chromewebstore.google.com") }
            Button("Install extension file") { importing = true }
            Button("Extensions") { sheet = "Extensions" }
            Button("Claude API key") { askKey = true }
        } label: { Image(systemName: "ellipsis.circle").frame(maxWidth: .infinity, minHeight: 32) }
    }

    private func list(_ name: String) -> some View {
        NavigationStack {
            List {
                switch name {
                case "Tabs":
                    Button("New tab") { browser.newTab(); sheet = nil }
                    ForEach(browser.tabs) { tab in
                        Button((tab.isPrivate ? "🕶 " : "") + tab.title) { browser.current = tab; sheet = nil }
                            .swipeActions { Button("Close", role: .destructive) { browser.close(tab) } }
                    }
                case "Extensions":
                    ForEach(browser.addons, id: \.uniqueIdentifier) { addon in
                        Button(addon.webExtension.displayName ?? addon.uniqueIdentifier) {
                            guard let vc = addon.action(for: browser.current)?.popupViewController else { return }
                            sheet = nil
                            Task { try? await Task.sleep(for: .milliseconds(500)); popup = Popup(controller: vc) }
                        }
                        .swipeActions { Button("Remove", role: .destructive) { browser.remove(addon) } }
                    }
                default:
                    ForEach(name == "History" ? browser.history : browser.bookmarks, id: \.self) { page in
                        Button(page.title) { browser.go(page.url.absoluteString); sheet = nil }
                    }
                    .onDelete { if name == "History" { browser.history.remove(atOffsets: $0) } else { browser.bookmarks.remove(atOffsets: $0) } }
                }
            }.navigationTitle(name)
        }
    }
}

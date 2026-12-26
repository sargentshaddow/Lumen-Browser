import SwiftUI
import WebKit

struct Page: Codable, Hashable { var title: String; var url: URL }

@MainActor @Observable
final class Tab: NSObject, Identifiable, WKNavigationDelegate, WKUIDelegate, WKWebExtensionTab, WKScriptMessageHandler {
    let id = UUID()
    let webView: WKWebView
    let isPrivate: Bool
    var url: URL?
    var title = "New tab"
    var home = true
    var shot: UIImage?
    @ObservationIgnored private var watches: [NSKeyValueObservation] = []
    @ObservationIgnored weak var browser: Browser?
    @ObservationIgnored weak var opener: Tab?

    init(browser: Browser, isPrivate: Bool, popup: WKWebViewConfiguration? = nil) {
        let config = popup ?? WKWebViewConfiguration()
        // A popup shares its opener's controller, so give it its own before adding handlers
        if popup != nil { config.userContentController = WKUserContentController() }
        // Without this some sites treat the app as an unknown browser
        config.applicationNameForUserAgent = "Version/26.0 Mobile/15E148 Safari/604.1"
        config.defaultWebpagePreferences.preferredHTTPSNavigationPolicy = .errorOnFailure
        config.preferences.isFraudulentWebsiteWarningEnabled = true
        if popup != nil {}
        else if isPrivate { config.websiteDataStore = .nonPersistent() }
        else { config.webExtensionController = browser.extensions }
        if browser.blockAds, let rules = browser.rules { config.userContentController.add(rules) }
        webView = WKWebView(frame: .zero, configuration: config)
        self.isPrivate = isPrivate
        self.browser = browser
        super.init()
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        webView.isFindInteractionEnabled = true
        config.userContentController.add(self, contentWorld: .defaultClient, name: "ask")
        // The Web Store changes pages without reloading, so watch the address directly
        watches = [webView.observe(\.url) { [weak self] w, _ in MainActor.assumeIsolated { self?.url = w.url } },
                   webView.observe(\.title) { [weak self] w, _ in MainActor.assumeIsolated { self?.title = w.title ?? "" } }]
    }

        // The Web Store only shows its real pages to desktop browsers
    func setAgent(for url: URL?) {
        webView.customUserAgent = url?.host() == "chromewebstore.google.com"
            ? "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0 Safari/537.36" : nil
    }
    func webView(_ w: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        if action.targetFrame?.isMainFrame == true { setAgent(for: action.request.url) }
        return action.shouldPerformDownload ? .download : .allow
    }
    func webView(_ w: WKWebView, didFinish n: WKNavigation!) {
        Task { await showOverview() }
        Task { await saveSiteName() }
        if !isPrivate, let url { browser?.record(Page(title: title, url: url)) }
    }
    func webView(_ w: WKWebView, createWebViewWith c: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        guard let browser else { return nil }
        let tab = Tab(browser: browser, isPrivate: isPrivate, popup: c)
        tab.opener = self
        tab.home = false
        browser.tabs.append(tab)
        if !isPrivate { browser.extensions.didOpenTab(tab) }
        browser.current = tab
        return tab.webView
    }
    func webViewDidClose(_ w: WKWebView) {
        let back = opener
        browser?.close(self)
        if let back, browser?.tabs.contains(where: { $0 === back }) == true { browser?.current = back }
    }

    func webView(_ w: WKWebView, didFailProvisionalNavigation n: WKNavigation!, withError error: Error) {
        if (error as NSError).code != NSURLErrorCancelled { browser?.message = "Couldn't open that page securely. \(error.localizedDescription)" }
    }
    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
        Task { await showOverview(ask: true) }
    }
    func url(for context: WKWebExtensionContext) -> URL? { webView.url }
    func title(for context: WKWebExtensionContext) -> String? { webView.title }

    func webView(for context: WKWebExtensionContext) -> WKWebView? { webView }
    func window(for context: WKWebExtensionContext) -> (any WKWebExtensionWindow)? { browser }
}

@MainActor @Observable
final class Browser: NSObject, WKWebExtensionControllerDelegate, WKWebExtensionWindow {
    var tabs: [Tab] = []
    var current: Tab! { didSet { if let current, !current.isPrivate { extensions.didActivateTab(current, previousActiveTab: oldValue) } } }
    var popup: Popup?
    var pending: (context: WKWebExtensionContext, temp: URL)?
    var bookmarks = Browser.load("bookmarks") { didSet { save(bookmarks, "bookmarks") } }
    var history = Browser.load("history") { didSet { save(history, "history") } }
    var addons: [WKWebExtensionContext] = []
    var message: String?
    var off = Set(UserDefaults.standard.stringArray(forKey: "off") ?? [])
    var blockAds: Bool { UserDefaults.standard.object(forKey: "ads") as? Bool ?? true }
    @ObservationIgnored let extensions = WKWebExtensionController()
    @ObservationIgnored var rules: WKContentRuleList?

    private let folder = URL.documentsDirectory.appending(path: "Extensions")

    override init() {
        super.init()
        extensions.delegate = self
        for name in ["apiKey", "geminiKey"] {
            if let old = UserDefaults.standard.string(forKey: name) {
                Keychain.set(name, old)
                UserDefaults.standard.removeObject(forKey: name)
            }
        }
        newTab()
        Task { await start() }
    }

    private func start() async {
        let hosts = ["doubleclick", "googlesyndication", "adservice", "adnxs", "taboola", "outbrain"]
        let json = "[" + hosts.map { #"{"trigger":{"url-filter":"\#($0)"},"action":{"type":"block"}}"# }
            .joined(separator: ",") + "]"
        rules = try? await WKContentRuleListStore.default()
            .compileContentRuleList(forIdentifier: "ads", encodedContentRuleList: json)
        if blockAds, let rules { current.webView.configuration.userContentController.add(rules) }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for file in files { await load(file) }
    }

    func newTab(isPrivate: Bool = false) {
        let tab = Tab(browser: self, isPrivate: isPrivate)
        tabs.append(tab)
        if !isPrivate { extensions.didOpenTab(tab) }
        current = tab
    }

    func close(_ tab: Tab) {
        tabs.removeAll { $0 === tab }
        if !tab.isPrivate { extensions.didCloseTab(tab, windowIsClosing: false) }
        if tabs.isEmpty { newTab() } else if current === tab { current = tabs.last }
    }

    func go(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return }
        var url: URL?
        if t.contains("://") { url = URL(string: t) }
        else if t.contains("."), !t.contains(" ") { url = URL(string: "https://" + t) }
        if url == nil {
            let engine = engines[UserDefaults.standard.string(forKey: "engine") ?? "Google"] ?? engines["Google"]!
            let q = t.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
            url = URL(string: engine + q)
        }
        current.home = false
        current.setAgent(for: url)
        current.webView.load(URLRequest(url: url!))
    }

    func record(_ page: Page) {
        var visits = UserDefaults.standard.dictionary(forKey: "visits") as? [String: Int] ?? [:]
        visits[page.url.absoluteString, default: 0] += 1
        UserDefaults.standard.set(visits, forKey: "visits")
        history = Array(([page] + history.filter { $0.url != page.url }).prefix(200)) }

    static func load(_ key: String) -> [Page] {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode([Page].self, from: $0) } ?? []
    }
    private func save(_ pages: [Page], _ key: String) {
        UserDefaults.standard.set(try? JSONEncoder().encode(pages), forKey: key)
    }

    // MARK: Extensions

    var storeID: String? {
        guard let url = current.url, url.host() == "chromewebstore.google.com" else { return nil }
        let last = url.lastPathComponent
        return last.count == 32 ? last : nil
    }

    func installFromStore(_ id: String) async {
        let link = "https://clients2.google.com/service/update2/crx?response=redirect&prodversion=140.0&acceptformat=crx3&x=id%3D\(id)%26uc"
        do {
            let (data, _) = try await URLSession.shared.data(from: URL(string: link)!)
            await install(data, name: id)
        } catch { message = error.localizedDescription }
    }

    func install(_ data: Data, name: String) async {
        var zip = data
        // A .crx is a zip with a header in front: "Cr24", version, header length
        if data.starts(with: Data("Cr24".utf8)), data.count > 12 {
            let length = data.dropFirst(8).prefix(4).reversed().reduce(0) { $0 << 8 | Int($1) }
            zip = Data(data.dropFirst(12 + length))
        }
        // Kept outside the extensions folder until you allow it
        let temp = URL.temporaryDirectory.appending(path: name + ".zip")
        do {
            try zip.write(to: temp)
            let ext = try await WKWebExtension(resourceBaseURL: temp)
            pending = (WKWebExtensionContext(for: ext), temp)
        } catch { message = "That extension doesn't work on iOS: \(error.localizedDescription)" }
    }

    var pendingAccess: String {
        guard let ext = pending?.context.webExtension else { return "" }
        let sites = ext.allRequestedMatchPatterns.map(\.string).sorted().joined(separator: ", ")
        let powers = ext.requestedPermissions.map(\.rawValue).sorted().joined(separator: ", ")
        return "\(ext.displayName ?? "This extension")\nWebsites: \(sites.isEmpty ? "none" : sites)\nPermissions: \(powers.isEmpty ? "none" : powers)"
    }

    func allowPending() {
        guard let temp = pending?.temp else { return }
        pending = nil
        let file = folder.appending(path: temp.lastPathComponent)
        try? FileManager.default.removeItem(at: file)
        do { try FileManager.default.moveItem(at: temp, to: file) } catch { message = error.localizedDescription; return }
        Task { if await load(file) { message = "Installed. Reload the page to use it." } }
    }

    @discardableResult
    private func load(_ file: URL) async -> Bool {
        do {
            let ext = try await WKWebExtension(resourceBaseURL: file)
            let context = WKWebExtensionContext(for: ext)
            context.uniqueIdentifier = file.lastPathComponent
            ext.requestedPermissions.forEach { context.setPermissionStatus(.grantedExplicitly, for: $0) }
            ext.allRequestedMatchPatterns.forEach { context.setPermissionStatus(.grantedExplicitly, for: $0) }
            if !off.contains(context.uniqueIdentifier) { try extensions.load(context) }
            addons.append(context)
            return true
        } catch {
            message = "That extension doesn't work on iOS: \(error.localizedDescription)"
            try? FileManager.default.removeItem(at: file)
            return false
        }
    }

    func enable(_ x: WKWebExtensionContext, _ on: Bool) {
        if on { off.remove(x.uniqueIdentifier); try? extensions.load(x) }
        else { off.insert(x.uniqueIdentifier); try? extensions.unload(x) }
        UserDefaults.standard.set(Array(off), forKey: "off")
    }

    var bookmarked: Bool { bookmarks.contains { $0.url == current.url } }
    func toggleBookmark() {
        guard !current.home, let url = current.url else { return }
        if bookmarked { bookmarks.removeAll { $0.url == url } }
        else { bookmarks.append(Page(title: current.title, url: url)) }
    }

    func remove(_ context: WKWebExtensionContext) {
        try? extensions.unload(context)
        addons.removeAll { $0 === context }
        try? FileManager.default.removeItem(at: folder.appending(path: context.uniqueIdentifier))
    }

    func webExtensionController(_ c: WKWebExtensionController, presentActionPopup action: WKWebExtension.Action,
                                for x: WKWebExtensionContext, completionHandler: @escaping (Error?) -> Void) {
        if let vc = action.popupViewController { popup = Popup(controller: vc) }
        completionHandler(nil)
    }

    func webExtensionController(_ c: WKWebExtensionController, openWindowsFor x: WKWebExtensionContext) -> [any WKWebExtensionWindow] { [self] }
    func webExtensionController(_ c: WKWebExtensionController, focusedWindowFor x: WKWebExtensionContext) -> (any WKWebExtensionWindow)? { self }
    func tabs(for context: WKWebExtensionContext) -> [any WKWebExtensionTab] { tabs.filter { !$0.isPrivate } }
    func activeTab(for context: WKWebExtensionContext) -> (any WKWebExtensionTab)? { current.isPrivate ? nil : current }
}

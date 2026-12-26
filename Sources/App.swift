import SwiftUI
import WebKit
import UniformTypeIdentifiers

func rgb(_ h: UInt) -> Color {
    Color(red: Double(h >> 16) / 255, green: Double(h >> 8 & 255) / 255, blue: Double(h & 255) / 255)
}
let themes: [String: Color] = ["Clay": rgb(0xd9714f), "Ocean": rgb(0x1e6fd9), "Forest": rgb(0x2e8b57), "Grape": rgb(0x7b4fd6),
    "Rose": rgb(0xe0527e), "Sunset": rgb(0xf07b2c), "Midnight": rgb(0x5661b3), "Gold": rgb(0xc99a14),
    "Teal": rgb(0x139c9c), "Crimson": rgb(0xc42b3a)]

let toolSymbols = ["back": "chevron.backward", "forward": "chevron.forward", "home": "house", "tabs": "square.on.square",
    "menu": "ellipsis", "bookmarks": "books.vertical", "history": "clock", "extensions": "puzzlepiece.extension",
    "newtab": "plus", "share": "square.and.arrow.up", "downloads": "arrow.down.circle", "reload": "arrow.clockwise"]
let defaultTools = "back,forward,home,tabs,menu"

@main struct LumenApp: App {
    @AppStorage("theme") private var theme = "Clay"
    @AppStorage("look") private var look = "System"
    var body: some Scene {
        WindowGroup {
            ContentView().tint(themes[theme])
                .preferredColorScheme(look == "Dark" ? .dark : look == "Light" ? .light : nil)
        }
    }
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

enum Screen: String, Identifiable { case tabs, menu, settings, bookmarks, history, extensions, downloads; var id: String { rawValue } }

struct ContentView: View {
    @State private var browser = Browser()
    @State private var text = ""
    @State private var screen: Screen?
    @State private var importing = false
    @State private var adding = false
    @State private var newLink = ""
    @AppStorage("frequent") private var showFrequent = true
    @AppStorage("tabList") private var tabList = false
    @AppStorage("tools") private var tools = defaultTools
    @AppStorage("theme") private var theme = "Clay"
    @FocusState private var typing: Bool
    @Environment(\.scenePhase) private var phase
    @Environment(\.colorScheme) private var scheme
    private var tab: Tab { browser.current }

    var body: some View {
        Group {
            if tab.home && tab.isPrivate { privateHome } else if tab.home { home } else { Web(view: tab.webView).id(tab.id) }
        }
        .safeAreaInset(edge: .bottom) { bar.environment(\.colorScheme, tab.isPrivate ? .dark : scheme) }
        .safeAreaInset(edge: .top, spacing: 0) {
            if tab.isPrivate {
                Label("PRIVATE TAB", systemImage: "eyeglasses").font(.caption.bold()).foregroundStyle(.white)
                    .frame(maxWidth: .infinity).padding(6).background(rgb(0x4b2a86))
            }
        }
        .onOpenURL { link in
            // lumen://open?url=... from the "Open in Lumen" shortcut; web addresses only
            guard let target = URLComponents(url: link, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "url" })?.value,
                  target.lowercased().hasPrefix("https://") || target.lowercased().hasPrefix("http://") else { return }
            screen = nil
            browser.newTab()
            browser.go(target)
        }
        .task { _ = await lumenSync(browser) }
        .onChange(of: phase) { Task { _ = await lumenSync(browser) } }
        .onChange(of: typing) {
            // Tapping the address bar highlights everything, ready to replace
            if typing { DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                UIApplication.shared.sendAction(#selector(UIResponder.selectAll(_:)), to: nil, from: nil, for: nil)
            } }
        }
        .onChange(of: tab.url) { if !typing { text = tab.url?.absoluteString ?? "" } }
        .onChange(of: tab.id) { text = tab.home ? "" : tab.url?.absoluteString ?? "" }
        .alert("Add bookmark", isPresented: $adding) {
            TextField("example.com", text: $newLink).textInputAutocapitalization(.never).autocorrectionDisabled()
            Button("Add") {
                if let url = URL(string: newLink.contains("://") ? newLink : "https://" + newLink), let host = url.host() {
                    browser.bookmarks.append(Page(title: host, url: url))
                }
                newLink = ""
            }
            Button("Cancel", role: .cancel) {}
        }
        .sheet(item: $screen) { s in
            Group { switch s {
            case .downloads: DownloadsView()
            case .tabs: tabsView
            case .menu: menu.presentationDetents([.medium])
            case .settings: SettingsView(browser: browser)
            case .bookmarks: pages("Bookmarks")
            case .history: pages("History")
            case .extensions: ExtensionsView(browser: browser) { screen = nil; importing = true }
            } }.modifier(Themed())
        }
        .sheet(item: Binding(get: { screen == nil ? browser.popup : nil }, set: { browser.popup = $0 })) { $0 }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.zip, UTType(filenameExtension: "crx")!]) { result in
            guard let url = try? result.get(), url.startAccessingSecurityScopedResource() else { return }
            defer { url.stopAccessingSecurityScopedResource() }
            guard let data = try? Data(contentsOf: url) else { return }
            Task { await browser.install(data, name: url.deletingPathExtension().lastPathComponent) }
        }
        .alert("Allow this extension?", isPresented: Binding(get: { browser.pending != nil }, set: { _ in })) {
            Button("Allow") { browser.allowPending() }
            Button("Cancel", role: .cancel) { browser.pending = nil }
        } message: { Text(browser.pendingAccess) }
        .alert(browser.message ?? "", isPresented: Binding(get: { browser.message != nil }, set: { _ in browser.message = nil })) {}
    }

    private var bar: some View {
        VStack(spacing: 8) {
            if let id = browser.storeID, !tab.home {
                Button("Add to Lumen", systemImage: "puzzlepiece.extension.fill") { Task { await browser.installFromStore(id) } }
                    .buttonStyle(.borderedProminent)
            }
            if typing && !text.isEmpty && text != tab.url?.absoluteString {
                Suggestions(browser: browser, text: text) { choice in typing = false; text = choice; browser.go(choice) }
            }
            HStack {
                Image(systemName: tab.isPrivate ? "eyeglasses" : "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search or enter address", text: $text)
                    .keyboardType(.webSearch).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .focused($typing).onSubmit { browser.go(text) }
                if !tab.home {
                    Button { browser.toggleBookmark() } label: { Image(systemName: browser.bookmarked ? "star.fill" : "star") }
                    Button { screen = .extensions } label: { Image(systemName: "puzzlepiece.extension") }
                    Button { tab.webView.reload() } label: { Image(systemName: "arrow.clockwise") }
                }
            }
            .padding(12).background(.quaternary, in: Capsule())
            HStack {
                ForEach(tools.split(separator: ",").map(String.init), id: \.self) { tool in
                    if tool == "share", let url = tab.url, !tab.home {
                        ShareLink(item: url) { Image(systemName: toolSymbols[tool]!).font(.title3.weight(.medium)).frame(maxWidth: .infinity, minHeight: 36) }
                    } else {
                        icon(toolSymbols[tool] ?? "questionmark") { run(tool) }
                    }
                }
            }
        }
        .padding(.horizontal).padding(.vertical, 8)
        .background(tab.isPrivate ? AnyShapeStyle(rgb(0x2a174d)) : AnyShapeStyle(.bar))
    }

    private func run(_ tool: String) {
        switch tool {
        case "back": tab.webView.goBack()
        case "forward": tab.webView.goForward()
        case "home": tab.home = true; text = ""
        case "reload": tab.webView.reload()
        case "newtab": browser.newTab()
        case "tabs": Task { if !tab.home { tab.shot = try? await tab.webView.takeSnapshot(configuration: nil) }; screen = .tabs }
        default: screen = Screen(rawValue: tool)
        }
    }

    private func icon(_ name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: name).font(.title3.weight(.medium)).frame(maxWidth: .infinity, minHeight: 36) }
    }

    private var privateHome: some View {
        VStack(spacing: 16) {
            Image(systemName: "eyeglasses").font(.system(size: 64))
            Text("You're in private mode").font(.title2.bold())
            Text("History and cookies from these tabs aren't kept. Websites, your internet provider and your network can still see your activity.")
                .multilineTextAlignment(.center).foregroundStyle(.white.opacity(0.7))
        }
        .padding(32).frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(.white).background(rgb(0x160b2b))
    }

    private var home: some View {
        ScrollView {
            VStack(spacing: 24) {
                Image(systemName: "sparkle").font(.system(size: 56)).foregroundStyle(.tint).padding(.top, 60)
                Text("Lumen").font(.system(.largeTitle, design: .serif).bold())
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4), spacing: 16) {
                    ForEach(browser.bookmarks.prefix(8), id: \.self) { page in
                        SiteTile(url: page.url) { browser.go(page.url.absoluteString) }
                    }
                    tile("Add", "plus") { adding = true }
                    tile("Bookmarks", "books.vertical") { screen = .bookmarks }
                    tile("History", "clock") { screen = .history }
                }
                if showFrequent && !browser.frequent.isEmpty {
                    Text("Often visited").font(.headline).frame(maxWidth: .infinity, alignment: .leading)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4), spacing: 16) {
                        ForEach(browser.frequent, id: \.self) { page in SiteTile(url: page.url) { browser.go(page.url.absoluteString) } }
                    }
                }
            }.padding()
        }
        .frame(maxWidth: .infinity)
        .background(LinearGradient(colors: [(themes[theme] ?? .orange).opacity(0.3), .clear], startPoint: .top, endPoint: .bottom))
    }

    private func tile(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: symbol).font(.title2).frame(width: 60, height: 60)
                    .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 18))
                Text(title).font(.caption).lineLimit(1).foregroundStyle(.primary)
            }
        }
    }

    // Stacked cards like Arc Search: swipe a card left to close it
    private var tabsView: some View {
        Group { if tabList {
            List(browser.tabs) { t in
                Button((t.isPrivate ? "🕶 " : "") + (t.home ? "Home" : t.title)) { browser.current = t; screen = nil }
                    .swipeActions { Button("Close", role: .destructive) { browser.close(t) } }
            }
        } else { ScrollView {
            VStack(spacing: -110) {
                ForEach(browser.tabs) { t in
                    TabCard(tab: t) { browser.current = t; screen = nil } close: { browser.close(t) }
                }
            }.padding()
        }
        .defaultScrollAnchor(.bottom)
        } }
        .safeAreaInset(edge: .bottom) {
            HStack {
                Button { browser.newTab(isPrivate: true); screen = nil } label: { Image(systemName: "eyeglasses") }
                Spacer()
                Button { browser.newTab(); screen = nil } label: {
                    Image(systemName: "plus").font(.title.bold()).padding(18).background(.tint, in: Circle()).foregroundStyle(.white)
                }
                Spacer()
                Button { tabList.toggle() } label: { Image(systemName: tabList ? "square.stack" : "list.bullet") }
                Button("Done") { screen = nil }
            }.padding(.horizontal, 32)
        }
    }

    private var menu: some View {
        ScrollView {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 3), spacing: 20) {
                tile("Bookmark", "bookmark") {
                    if !tab.home, let url = tab.url { browser.bookmarks.append(Page(title: tab.title, url: url)) }
                    screen = nil
                }
                tile("Bookmarks", "books.vertical") { screen = .bookmarks }
                tile("History", "clock") { screen = .history }
                tile("Find", "text.magnifyingglass") { screen = nil; tab.webView.findInteraction?.presentFindNavigator(showingReplace: false) }
                tile("Web Store", "bag") { browser.go("https://chromewebstore.google.com"); screen = nil }
                tile("Add file", "doc.badge.plus") {
                    screen = nil
                    Task { try? await Task.sleep(for: .seconds(0.6)); importing = true }
                }
                tile("Extensions", "puzzlepiece.extension") { screen = .extensions }
                tile("Downloads", "arrow.down.circle") { screen = .downloads }
                tile("Settings", "gearshape") { screen = .settings }
            }.padding()
            if let url = tab.url, !tab.home { ShareLink("Share page", item: url) }
        }
    }

    private func pages(_ name: String) -> some View {
        NavigationStack {
            List {
                ForEach(name == "History" ? browser.history : browser.bookmarks, id: \.self) { page in
                    Button(page.title) { browser.go(page.url.absoluteString); screen = nil }
                }
                .onDelete { if name == "History" { browser.history.remove(atOffsets: $0) } else { browser.bookmarks.remove(atOffsets: $0) } }
            }.navigationTitle(name)
        }
    }
}

struct TabCard: View {
    let tab: Tab
    let open: () -> Void
    let close: () -> Void
    @State private var drag: CGFloat = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text((tab.isPrivate ? "🕶 Private · " : "") + (tab.home ? "Home" : tab.title)).font(.headline).lineLimit(1)
                .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                .foregroundStyle(tab.isPrivate ? .white : .primary).background(tab.isPrivate ? rgb(0x4b2a86) : .clear)
            Color.clear.overlay(alignment: .top) {
                if let shot = tab.shot, !tab.home { Image(uiImage: shot).resizable().scaledToFill() }
                else { Image(systemName: "sparkle").font(.largeTitle).padding(40) }
            }.clipped()
        }
        .frame(height: 240).background(Color(.secondarySystemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 24)).shadow(radius: 8)
        .offset(x: drag).onTapGesture(perform: open)
        .gesture(DragGesture(minimumDistance: 30)
            .onChanged { drag = min(0, $0.translation.width) }
            .onEnded { if $0.translation.width < -100 { close() } else { drag = 0 } })
    }
}

struct SettingsView: View {
    let browser: Browser
    @AppStorage("theme") private var theme = "Clay"
    @AppStorage("look") private var look = "System"
    @State private var key = Keychain.get("apiKey")
    @AppStorage("auto") private var auto = false
    @AppStorage("ads") private var ads = true
    @AppStorage("engine") private var engine = "Google"
    @AppStorage("aiNames") private var aiNames = false
    @AppStorage("tintIcons") private var tinted = true
    @AppStorage("frequent") private var frequent = true
    @State private var importing = false
    @AppStorage("tools") private var tools = defaultTools
    @AppStorage("provider") private var provider = "Claude"
    @State private var geminiKey = Keychain.get("geminiKey")

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    NavigationLink("Themes") { ThemesView() }
                    Picker("Search engine", selection: $engine) { ForEach(engines.keys.sorted(), id: \.self) { Text($0) } }
                    Toggle("Often visited sites on home", isOn: $frequent)
                    Button("Import bookmarks (.html)") { importing = true }
                }
                Section("Home icons") { Toggle("Theme-coloured icons", isOn: $tinted) }
                Section("Site names") {
                    Toggle("Short names using Gemini (free)", isOn: $aiNames)
                    if aiNames { SecureField("Google AI Studio key", text: $geminiKey) }
                }
                SyncSection(browser: browser)
                Section("Toolbar") { NavigationLink("Customise buttons") { ToolbarSettings(tools: $tools) } }
                Section("AI overview") {
                    Picker("Provider", selection: $provider) { Text("Claude").tag("Claude"); Text("Google Gemini").tag("Gemini") }
                    if provider == "Gemini" {
                        SecureField("Google AI Studio key", text: $geminiKey)
                        Link("Get a free key", destination: URL(string: "https://aistudio.google.com/apikey")!)
                    } else {
                        SecureField("Claude API key", text: $key)
                    }
                    Toggle("Show overviews automatically", isOn: $auto)
                }
                Section("Privacy") {
                    Toggle("Block ads (new tabs)", isOn: $ads)
                    Button("Clear history, cookies and site data", role: .destructive) {
                        browser.history = []
                        WKWebsiteDataStore.default().removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast) {}
                    }
                }
            }.navigationTitle("Settings")
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.html]) { if let url = try? $0.get() { browser.importBookmarks(url) } }
        .alert(browser.message ?? "", isPresented: Binding(get: { browser.message != nil }, set: { _ in browser.message = nil })) {}
        .onChange(of: key) { Keychain.set("apiKey", key) }
        .onChange(of: geminiKey) { Keychain.set("geminiKey", geminiKey) }
    }
}

struct ToolbarSettings: View {
    @Binding var tools: String
    private var on: [String] { tools.split(separator: ",").map(String.init) }

    var body: some View {
        List {
            Section("Shown (drag to reorder, swipe to remove)") {
                ForEach(on, id: \.self) { t in
                    Label(t.capitalized, systemImage: toolSymbols[t] ?? "questionmark").deleteDisabled(t == "menu")
                }
                .onMove { from, to in var list = on; list.move(fromOffsets: from, toOffset: to); tools = list.joined(separator: ",") }
                .onDelete { var list = on; list.remove(atOffsets: $0); tools = list.joined(separator: ",") }
            }
            Section("Add") {
                ForEach(toolSymbols.keys.sorted().filter { !on.contains($0) }, id: \.self) { t in
                    Button(t.capitalized, systemImage: toolSymbols[t]!) { if on.count < 7 { tools += "," + t } }
                }
            }
        }
        .navigationTitle("Toolbar").toolbar { EditButton() }
    }
}

struct ExtensionsView: View {
    let browser: Browser
    let addFile: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("Installed") {
                    if browser.addons.isEmpty { Text("No extensions yet").foregroundStyle(.secondary) }
                    ForEach(browser.addons, id: \.uniqueIdentifier) { x in
                        let on = !browser.off.contains(x.uniqueIdentifier)
                        HStack(spacing: 12) {
                            Button {
                                if on, !browser.current.isPrivate { x.performAction(for: browser.current) }
                            } label: {
                                HStack(spacing: 12) {
                                    if let image = x.webExtension.icon(for: CGSize(width: 40, height: 40)) {
                                        Image(uiImage: image).resizable().frame(width: 40, height: 40)
                                    } else { Image(systemName: "puzzlepiece.extension.fill").font(.title).frame(width: 40) }
                                    VStack(alignment: .leading) {
                                        Text(x.webExtension.displayName ?? "Extension").foregroundStyle(.primary)
                                        Text(x.webExtension.displayDescription ?? "").font(.caption).foregroundStyle(.secondary).lineLimit(2)
                                    }
                                }
                            }.buttonStyle(.plain)
                            Spacer()
                            Toggle("", isOn: Binding(get: { on }, set: { browser.enable(x, $0) })).labelsHidden()
                        }
                        .swipeActions { Button("Remove", role: .destructive) { browser.remove(x) } }
                    }
                }
                Section("Get more") {
                    Button("Chrome Web Store", systemImage: "bag") { browser.go("https://chromewebstore.google.com"); dismiss() }
                    Button("Install from file", systemImage: "doc.badge.plus", action: addFile)
                }
            }.navigationTitle("Extensions")
        }
        .presentationDetents([.medium, .large])
        .sheet(item: Binding(get: { browser.popup }, set: { browser.popup = $0 })) { $0 }
    }
}

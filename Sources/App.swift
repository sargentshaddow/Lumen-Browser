import SwiftUI
import WebKit
import UniformTypeIdentifiers

let themes: [String: Color] = ["Clay": .orange, "Ocean": .blue, "Forest": .green, "Grape": .purple, "Rose": .pink]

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

enum Screen: String, Identifiable { case tabs, menu, settings, bookmarks, history; var id: String { rawValue } }

struct ContentView: View {
    @State private var browser = Browser()
    @State private var text = ""
    @State private var screen: Screen?
    @State private var importing = false
    @AppStorage("theme") private var theme = "Clay"
    @FocusState private var typing: Bool
    private var tab: Tab { browser.current }

    var body: some View {
        Group {
            if tab.home { home } else { Web(view: tab.webView).id(tab.id) }
        }
        .safeAreaInset(edge: .bottom) { bar }
        .onChange(of: tab.url) { if !typing { text = tab.url?.absoluteString ?? "" } }
        .onChange(of: tab.id) { text = tab.home ? "" : tab.url?.absoluteString ?? "" }
        .sheet(item: $screen) { s in
            switch s {
            case .tabs: tabsView
            case .menu: menu.presentationDetents([.medium])
            case .settings: SettingsView(browser: browser)
            case .bookmarks: pages("Bookmarks")
            case .history: pages("History")
            }
        }
        .sheet(item: $browser.popup) { $0 }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.zip, UTType(filenameExtension: "crx")!]) { result in
            guard let url = try? result.get(), url.startAccessingSecurityScopedResource() else { return }
            defer { url.stopAccessingSecurityScopedResource() }
            guard let data = try? Data(contentsOf: url) else { return }
            Task { await browser.install(data, name: url.deletingPathExtension().lastPathComponent) }
        }
        .alert(browser.message ?? "", isPresented: Binding(get: { browser.message != nil }, set: { _ in browser.message = nil })) {}
    }

    private var bar: some View {
        VStack(spacing: 8) {
            if let id = browser.storeID, !tab.home {
                Button("Add to Lumen", systemImage: "puzzlepiece.extension.fill") { Task { await browser.installFromStore(id) } }
                    .buttonStyle(.borderedProminent)
            }
            HStack {
                Image(systemName: tab.isPrivate ? "eyeglasses" : "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search or enter address", text: $text)
                    .keyboardType(.webSearch).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .focused($typing).onSubmit { browser.go(text) }
                if !tab.home { Button { tab.webView.reload() } label: { Image(systemName: "arrow.clockwise") } }
            }
            .padding(12).background(.quaternary, in: Capsule())
            HStack {
                icon("chevron.backward") { tab.webView.goBack() }
                icon("chevron.forward") { tab.webView.goForward() }
                icon("house") { tab.home = true; text = "" }
                icon("square.on.square") {
                    Task { if !tab.home { tab.shot = try? await tab.webView.takeSnapshot(configuration: nil) }; screen = .tabs }
                }
                icon("ellipsis") { screen = .menu }
            }
        }
        .padding(.horizontal).padding(.vertical, 8).background(.bar)
    }

    private func icon(_ name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: name).font(.title3.weight(.medium)).frame(maxWidth: .infinity, minHeight: 36) }
    }

    private var home: some View {
        ScrollView {
            VStack(spacing: 24) {
                Image(systemName: "sparkle").font(.system(size: 56)).foregroundStyle(.tint).padding(.top, 60)
                Text("Lumen").font(.system(.largeTitle, design: .serif).bold())
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4), spacing: 16) {
                    ForEach(browser.bookmarks.prefix(8), id: \.self) { page in
                        tile(page.title, "bookmark.fill") { browser.go(page.url.absoluteString) }
                    }
                    tile("Bookmarks", "books.vertical") { screen = .bookmarks }
                    tile("History", "clock") { screen = .history }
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
        ScrollView {
            VStack(spacing: -110) {
                ForEach(browser.tabs) { t in
                    TabCard(tab: t) { browser.current = t; screen = nil } close: { browser.close(t) }
                }
            }.padding()
        }
        .defaultScrollAnchor(.bottom)
        .safeAreaInset(edge: .bottom) {
            HStack {
                Button { browser.newTab(isPrivate: true); screen = nil } label: { Image(systemName: "eyeglasses") }
                Spacer()
                Button { browser.newTab(); screen = nil } label: {
                    Image(systemName: "plus").font(.title.bold()).padding(18).background(.tint, in: Circle()).foregroundStyle(.white)
                }
                Spacer()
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
            Text(tab.home ? "Home" : tab.title).font(.headline).lineLimit(1).padding(12)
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
    @AppStorage("apiKey") private var key = ""
    @AppStorage("auto") private var auto = false
    @AppStorage("ads") private var ads = true

    var body: some View {
        NavigationStack {
            Form {
                Section("Appearance") {
                    Picker("Mode", selection: $look) { ForEach(["System", "Light", "Dark"], id: \.self) { Text($0) } }
                    Picker("Theme", selection: $theme) { ForEach(themes.keys.sorted(), id: \.self) { Text($0) } }
                }
                Section("App icon") {
                    ForEach(["Default", "Midnight", "Ocean", "Sunset"], id: \.self) { name in
                        Button(name) { UIApplication.shared.setAlternateIconName(name == "Default" ? nil : name) }
                    }
                }
                Section("Claude") {
                    SecureField("API key", text: $key)
                    Toggle("Show overviews automatically (uses credit)", isOn: $auto)
                }
                Section("Privacy") {
                    Toggle("Block ads (new tabs)", isOn: $ads)
                    Button("Clear history", role: .destructive) { browser.history = [] }
                }
                Section("Extensions") {
                    if browser.addons.isEmpty { Text("None installed") }
                    ForEach(browser.addons, id: \.uniqueIdentifier) { addon in
                        Button(addon.webExtension.displayName ?? "Extension") {
                            if !browser.current.isPrivate { addon.performAction(for: browser.current) }
                        }
                        .swipeActions { Button("Remove", role: .destructive) { browser.remove(addon) } }
                    }
                }
            }.navigationTitle("Settings")
        }
        .sheet(item: Binding(get: { browser.popup }, set: { browser.popup = $0 })) { $0 }
    }
}

import SwiftUI

// Syncs bookmarks, theme and search engine through a private GitHub repository
@MainActor
func lumenSync(_ browser: Browser) async -> String {
    let defaults = UserDefaults.standard
    let repo = defaults.string(forKey: "repo") ?? "", token = Keychain.get("sync")
    guard !repo.isEmpty, !token.isEmpty, let api = URL(string: "https://api.github.com/repos/" + repo) else { return "Add your repository and token first." }
    func call(_ url: URL, _ body: [String: String]? = nil) async throws -> (Int, [String: Any]) {
        var r = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        r.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        if let body { r.httpMethod = "PUT"; r.httpBody = try JSONSerialization.data(withJSONObject: body) }
        let (data, response) = try await URLSession.shared.data(for: r)
        return ((response as? HTTPURLResponse)?.statusCode ?? 0, (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:])
    }
    struct State: Codable { var bookmarks: [[String]]; var theme: String; var engine: String }
    do {
        let (status, info) = try await call(api)
        guard status == 200 else { return "Couldn't open that repository." }
        guard info["private"] as? Bool == true else { return "That repository is public. Make it private first." }
        let file = api.appending(path: "contents/lumen-sync.json")
        let (found, old) = try await call(file)
        guard found == 200 || found == 404 else { return "Couldn't read the sync file." }
        let remote = (old["content"] as? String).flatMap { Data(base64Encoded: $0, options: .ignoreUnknownCharacters) }
            .flatMap { try? JSONDecoder().decode(State.self, from: $0) }
        let basis = defaults.data(forKey: "basis").flatMap { try? JSONDecoder().decode(State.self, from: $0) }
        let local = browser.bookmarks.map { [$0.title, $0.url.absoluteString] }
        let before = Set(basis?.bookmarks.map { $0[1] } ?? []), here = Set(local.map { $0[1] })
        var merged = (remote?.bookmarks ?? []).filter { !before.contains($0[1]) || here.contains($0[1]) }
        for m in local where !before.contains(m[1]) && !merged.contains(where: { $0[1] == m[1] }) { merged.append(m) }
        func pick(_ mine: String, _ theirs: String?, _ last: String?) -> String {
            guard let theirs else { return mine }
            return last != nil && last != mine ? mine : theirs
        }
        let state = State(bookmarks: merged,
                          theme: pick(defaults.string(forKey: "theme") ?? "Clay", remote?.theme, basis?.theme),
                          engine: pick(defaults.string(forKey: "engine") ?? "Google", remote?.engine, basis?.engine))
        let data = try JSONEncoder().encode(state)
        var body = ["message": "Lumen sync", "content": data.base64EncodedString()]
        body["sha"] = old["sha"] as? String
        let (saved, _) = try await call(file, body)
        guard saved == 200 || saved == 201 else { return "Couldn't save. Check the token can write to the repository." }
        browser.bookmarks = merged.compactMap { m in URL(string: m[1]).map { Page(title: m[0], url: $0) } }
        defaults.set(state.theme, forKey: "theme")
        defaults.set(state.engine, forKey: "engine")
        defaults.set(data, forKey: "basis")
        return "Synced."
    } catch { return "Sync failed: \(error.localizedDescription)" }
}

struct SyncSection: View {
    let browser: Browser
    @AppStorage("repo") private var repo = ""
    @State private var token = Keychain.get("sync")
    @State private var result = ""
    var body: some View {
        Section("Sync") {
            TextField("username/lumen-sync", text: $repo).textInputAutocapitalization(.never).autocorrectionDisabled()
            SecureField("GitHub token", text: $token).onChange(of: token) { Keychain.set("sync", token) }
            Button("Sync now") { Task { result = await lumenSync(browser) } }
            if !result.isEmpty { Text(result).foregroundStyle(.secondary) }
        }
    }
}

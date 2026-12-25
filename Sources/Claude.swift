import WebKit

extension Tab {
    // Puts Claude's card at the top of Google results, where the AI Overview usually sits
    func showOverview(ask: Bool = false) async {
        guard let url = webView.url, ["www.google.com", "www.google.com.au", "duckduckgo.com", "www.bing.com", "search.brave.com", "www.ecosia.org"].contains(url.host() ?? ""), ["/", "/search"].contains(url.path),
              let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "q" })?.value else { return }
        let gemini = UserDefaults.standard.string(forKey: "provider") == "Gemini"
        let name = gemini ? "Gemini" : "Claude"
        let key = Keychain.get(gemini ? "geminiKey" : "apiKey")
        let auto = UserDefaults.standard.bool(forKey: "auto") && !isPrivate
        if key.isEmpty { await draw("Add your \(name) API key in Lumen's Settings to get overviews here.", button: false, name: name); return }
        guard ask || auto else { await draw("", button: true, name: name); return }
        await draw("Thinking…", button: false, name: name)
        let answer = gemini ? await Self.askGemini(query, key: key) : await Self.ask(query, key: key)
        if webView.url == url { await draw(answer, button: false, name: name) }
    }

    private func draw(_ text: String, button: Bool, name: String) async {
        let js = """
        let c = document.getElementById('lumen');
        if (!c) {
          c = document.createElement('div'); c.id = 'lumen';
          const at = document.getElementById('rcnt') || document.getElementById('main') || document.body;
          at.prepend(c);
        }
        c.style.cssText = 'margin:12px;padding:16px;border-radius:18px;border:1px solid ' + hex + '66;background:' + hex + '18;font:16px/1.5 -apple-system;white-space:pre-wrap';
        c.textContent = '✳︎ ' + name + ' overview';
        const p = document.createElement(button ? 'button' : 'div');
        p.textContent = button ? 'Show overview' : text;
        p.style.cssText = button ? 'display:block;margin-top:8px;padding:8px 16px;border:0;border-radius:20px;background:' + hex + ';color:white' : 'margin-top:8px';
        if (button) p.onclick = e => e.isTrusted && window.webkit.messageHandlers.ask.postMessage('');
        c.append(p);
        """
        _ = try? await webView.callAsyncJavaScript(js, arguments: ["text": text, "button": button, "name": name, "hex": String(format: "#%06x", themeHex[UserDefaults.standard.string(forKey: "theme") ?? "Clay"] ?? 0xd9714f)], contentWorld: .defaultClient)
    }

    private static func askGemini(_ query: String, key: String) async -> String {
        var request = URLRequest(url: URL(string: "https://generativelanguage.googleapis.com/v1beta/models/gemini-3.5-flash-lite:generateContent")!)
        request.httpMethod = "POST"
        request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: ["contents": [["parts": [["text":
            "Give a search overview in under 100 words, plain text. Say if unsure. Query: " + query]]]]])
        struct Reply: Decodable {
            struct Part: Decodable { let text: String? }
            struct Content: Decodable { let parts: [Part] }
            struct Candidate: Decodable { let content: Content }
            let candidates: [Candidate]
        }
        guard let (data, _) = try? await URLSession.shared.data(for: request),
              let text = try? JSONDecoder().decode(Reply.self, from: data).candidates.first?.content.parts.compactMap(\.text).joined()
        else { return "Couldn't get an overview. Check your key, free limit and connection." }
        return text
    }

    private static func ask(_ query: String, key: String) async -> String {
        var request = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
        request.httpMethod = "POST"
        request.setValue(key, forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: [
            "model": "claude-haiku-5-5", "max_tokens": 1000,
            "system": "Give a search overview in under 100 words, plain text. Say when you're unsure or facts may have changed.",
            "messages": [["role": "user", "content": query]]
        ])
        struct Reply: Decodable { struct Block: Decodable { let text: String? }; let content: [Block] }
        guard let (data, _) = try? await URLSession.shared.data(for: request),
              let reply = try? JSONDecoder().decode(Reply.self, from: data)
        else { return "Couldn't get an overview. Check your key, credit and connection." }
        return reply.content.compactMap(\.text).joined()
    }
}

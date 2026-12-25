import WebKit

extension Tab {
    // Puts Claude's card at the top of Google results, where the AI Overview usually sits
    func showOverview(ask: Bool = false) async {
        guard let url = webView.url, url.host()?.contains("google.") == true, url.path == "/search",
              let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "q" })?.value else { return }
        let key = UserDefaults.standard.string(forKey: "apiKey") ?? ""
        let auto = UserDefaults.standard.bool(forKey: "auto")
        if key.isEmpty { await draw("Add your Claude API key in Lumen's Settings to get overviews here.", button: false); return }
        guard ask || auto else { await draw("", button: true); return }
        await draw("Thinking…", button: false)
        let answer = await Self.ask(query, key: key)
        if webView.url == url { await draw(answer, button: false) }
    }

    private func draw(_ text: String, button: Bool) async {
        let js = """
        let c = document.getElementById('lumen');
        if (!c) {
          c = document.createElement('div'); c.id = 'lumen';
          const at = document.getElementById('rcnt') || document.getElementById('main') || document.body;
          at.prepend(c);
        }
        c.style.cssText = 'margin:12px;padding:16px;border-radius:18px;border:1px solid #d9775766;background:#d9775718;font:16px/1.5 -apple-system;white-space:pre-wrap';
        c.textContent = '✳︎ Claude overview';
        const p = document.createElement(button ? 'button' : 'div');
        p.textContent = button ? 'Show overview' : text;
        p.style.cssText = button ? 'display:block;margin-top:8px;padding:8px 16px;border:0;border-radius:20px;background:#d97757;color:white' : 'margin-top:8px';
        if (button) p.onclick = () => window.webkit.messageHandlers.ask.postMessage('');
        c.append(p);
        """
        _ = try? await webView.callAsyncJavaScript(js, arguments: ["text": text, "button": button], contentWorld: .defaultClient)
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

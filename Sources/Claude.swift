import SwiftUI

struct ClaudeCard: View {
    let query: String
    @AppStorage("apiKey") private var key = ""
    @State private var answer = ""
    @State private var busy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Claude overview", systemImage: "sparkles").font(.headline)
            if !answer.isEmpty {
                ScrollView { Text(LocalizedStringKey(answer)).textSelection(.enabled) }.frame(maxHeight: 180)
            } else if busy {
                ProgressView()
            } else if key.isEmpty {
                Link("Ask in claude.ai (or add an API key in the menu)", destination: claudeLink)
            } else {
                Button("Get overview") { Task { await ask() } }
            }
        }
        .padding().frame(maxWidth: .infinity, alignment: .leading)
        .background(.orange.opacity(0.12))
    }

    private var claudeLink: URL {
        var c = URLComponents(string: "https://claude.ai/new")!
        c.queryItems = [.init(name: "q", value: query)]
        return c.url!
    }

    private func ask() async {
        busy = true
        defer { busy = false }
        var request = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
        request.httpMethod = "POST"
        request.setValue(key, forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: [
            "model": "claude-haiku-5-5", "max_tokens": 1000,
            "system": "Give a short search overview in under 120 words. Say when you're unsure or the facts may have changed.",
            "messages": [["role": "user", "content": query]]
        ])
        struct Reply: Decodable { struct Block: Decodable { let text: String? }; let content: [Block] }
        do {
            let (data, _) = try await URLSession.shared.data(for: request)
            answer = try JSONDecoder().decode(Reply.self, from: data).content.compactMap(\.text).joined()
        } catch { answer = "Couldn't get an overview. Check your API key, credit and connection." }
    }
}

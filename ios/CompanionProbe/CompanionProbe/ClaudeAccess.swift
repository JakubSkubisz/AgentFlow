// How this user reaches Claude (ADR 0010). Every user brings their own Claude:
//  - plan:   Ask Claude goes through the server to Claude Code on the user's Mac, signed in
//            with their Pro/Max plan (or whatever account they signed Claude Code into).
//  - apiKey: Ask Claude goes straight from this iPhone to the Claude API with the user's own
//            key. The key lives only in this iPhone's Keychain; it never reaches our server.
// Claude Code requests always run on the user's Mac, either way.
import Foundation
import Security

enum ClaudeAccess: String {
    case plan, apiKey

    private static let key = "claudeAccess"
    static var current: ClaudeAccess? {
        get { UserDefaults.standard.string(forKey: key).flatMap(ClaudeAccess.init(rawValue:)) }
        set { UserDefaults.standard.set(newValue?.rawValue, forKey: key) }
    }
}

/// The user's Anthropic API key, in the Keychain (this device only, readable after first unlock
/// so Ask still works with the phone locked).
enum APIKeyStore {
    private static let base: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "agentflow.claude",
        kSecAttrAccount as String: "anthropic-api-key",
    ]

    static func save(_ key: String) -> Bool {
        delete()
        var q = base
        q[kSecValueData as String] = Data(key.utf8)
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }

    static func load() -> String? {
        var q = base
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    @discardableResult
    static func delete() -> Bool {
        SecItemDelete(base as CFDictionary) == errSecSuccess
    }

    static var hasKey: Bool { load() != nil }
}

/// Ask Claude directly with the user's own key: one Claude API (Messages) request over HTTPS.
/// Swift has no official Anthropic SDK, so this is the documented raw HTTP request.
struct DirectClaude {
    struct Answer { let watch: String; let answer: String; let model: String; let costUSD: Double? }
    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    static let model = "claude-opus-5-5"
    private static let base = URL(string: "https://api.anthropic.com/v1")!
    private static let system = """
        The user spoke this question into their Garmin watch; it is a speech-to-text transcript \
        that may contain small recognition errors. Answer it. watch: the answer in at most 12 words \
        for a small watch screen. answer: the full answer in Markdown, concise. You cannot take \
        actions; if asked to, say what the user could do.
        """

    private static func request(_ path: String, key: String, method: String = "GET") -> URLRequest {
        var r = URLRequest(url: base.appendingPathComponent(path))
        r.httpMethod = method
        r.setValue(key, forHTTPHeaderField: "x-api-key")
        r.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        r.setValue("application/json", forHTTPHeaderField: "content-type")
        return r
    }

    /// Checks the key without using any tokens (lists models).
    static func check(key: String) async -> String? {
        var r = request("models", key: key)
        r.url = URL(string: "https://api.anthropic.com/v1/models?limit=1")
        r.timeoutInterval = 20
        do {
            let (_, resp) = try await URLSession.shared.data(for: r)
            switch (resp as? HTTPURLResponse)?.statusCode ?? 0 {
            case 200: return nil
            case 401: return "That key was refused. Check it in the Claude Console."
            case 403: return "That key isn't allowed to use Claude."
            default: return "Couldn't check the key. Try again."
            }
        } catch {
            return "Couldn't reach Claude. Check your connection."
        }
    }

    static func ask(_ prompt: String, key: String) async throws -> Answer {
        var r = request("messages", key: key, method: "POST")
        r.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta")
        r.timeoutInterval = 75
        let schema: [String: Any] = [
            "type": "object",
            "properties": ["watch": ["type": "string"], "answer": ["type": "string"]],
            "required": ["watch", "answer"], "additionalProperties": false,
        ]
        let body: [String: Any] = [
            "model": model, "max_tokens": 16000, "system": system,
            "messages": [["role": "user", "content": prompt]],
            "output_config": ["effort": "low", "format": ["type": "json_schema", "schema": schema]],
            "fallbacks": "default",
        ]
        r.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await URLSession.shared.data(for: r)
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            switch status {
            case 401: throw Failure(message: "Your API key was refused. Update it in Setup.")
            case 429: throw Failure(message: "Your API key hit a rate limit. Wait a bit.")
            case 400: throw Failure(message: "Claude couldn't take this request. Check your API account.")
            case 500...599: throw Failure(message: "Claude is busy. Try again.")
            default: throw Failure(message: "Couldn't ask Claude (\(status)).")
            }
        }
        guard let j = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw Failure(message: "Claude's reply couldn't be read.")
        }
        switch j["stop_reason"] as? String {
        case "refusal": throw Failure(message: "Claude declined to answer that.")
        case "max_tokens": throw Failure(message: "Claude's answer was cut off. Try a narrower question.")
        default: break
        }
        // Only text after the last fallback block is the final answer.
        let blocks = j["content"] as? [[String: Any]] ?? []
        let lastFallback = blocks.lastIndex { $0["type"] as? String == "fallback" } ?? -1
        let text = blocks.enumerated()
            .filter { $0.offset > lastFallback && $0.element["type"] as? String == "text" }
            .compactMap { $0.element["text"] as? String }
            .joined()
        guard let out = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
              let answer = out["answer"] as? String, !answer.isEmpty else {
            throw Failure(message: "Claude's reply couldn't be read.")
        }
        let served = j["model"] as? String ?? model
        var cost: Double?
        if served == model, let u = j["usage"] as? [String: Any] {   // estimate at Opus 5.5 list prices
            let inTok = (u["input_tokens"] as? Double) ?? 0
            let outTok = (u["output_tokens"] as? Double) ?? 0
            cost = inTok * 4e-6 + outTok * 20e-6
        }
        return Answer(watch: (out["watch"] as? String) ?? answer, answer: answer, model: served, costUSD: cost)
    }
}

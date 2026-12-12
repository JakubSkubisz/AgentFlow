// Phase 5 (ADR 0012): email sign-in, devices, risky-command setting, always-allowed
// commands and token rotation. The server never stores the email address.
import Foundation

extension BackendClient {
    var accountID: String? {
        get { UserDefaults.standard.string(forKey: "accountID") }
        set { UserDefaults.standard.set(newValue, forKey: "accountID") }
    }

    private var tokenIssuedAt: Date? {
        get { UserDefaults.standard.object(forKey: "tokenIssuedAt") as? Date }
        set { UserDefaults.standard.set(newValue, forKey: "tokenIssuedAt") }
    }

    func signOut() { token = nil; accountID = nil; tokenIssuedAt = nil }

    func sendEmailCode(_ email: String) async throws {
        struct R: Decodable { let sent: Bool }
        let _: R = try await json("POST", "/v0/auth/email/start", body: ["email": email], auth: false)
    }

    /// Signs in. A phone that was paired before accounts existed sends its old token so its
    /// watch and Mac move into the new account; that old token is then retired.
    @discardableResult
    func verifyEmailCode(_ email: String, code: String, label: String) async throws -> Bool {
        struct R: Decodable { let account_id: String; let token: String; let new_account: Bool }
        var req = try request("POST", "/v0/auth/email/verify", auth: false)
        if let old = token { req.setValue("Bearer \(old)", forHTTPHeaderField: "Authorization") }
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: [
            "email": email, "code": code, "device_label": label, "device_model": "iPhone"])
        let (data, resp) = try await URLSession.shared.data(for: req)
        try check(resp, data)
        let r = try JSONDecoder().decode(R.self, from: data)
        token = r.token
        accountID = r.account_id
        tokenIssuedAt = Date()
        return r.new_account
    }

    struct AccountInfo: Decodable {
        struct Device: Decodable, Identifiable { let id, label, model, kind, added: String; let this_device: Bool }
        struct Rule: Decodable, Identifiable { let id, project, rule: String }
        let account_id: String
        let risky_mode: String
        let devices: [Device]
        let allow_rules: [Rule]
        struct Usage: Decodable { let used_minutes: Double; let limit_minutes: Int }
        let transcription: Usage?
    }

    func account() async throws -> AccountInfo {
        let req = try request("GET", "/v0/account")
        let (data, resp) = try await URLSession.shared.data(for: req)
        try check(resp, data)
        return try JSONDecoder().decode(AccountInfo.self, from: data)
    }

    func setRiskyMode(_ mode: String) async throws {
        struct R: Decodable { let risky_mode: String }
        let _: R = try await json("PUT", "/v0/account/settings", body: ["risky_mode": mode])
    }

    func removeDevice(_ id: String) async throws { try await delete("/v0/account/devices/\(id)") }
    func removeRule(_ id: String) async throws { try await delete("/v0/account/allow-rules/\(id)") }

    /// The 6-digit code shown on a watch or Mac. Returns "watch" or "mac".
    func confirmPairing(code: String) async throws -> String {
        struct R: Decodable { let kind: String }
        let r: R = try await json("POST", "/v0/pairing/confirm", body: ["code": code])
        return r.kind
    }

    /// Swaps the token for a fresh one once a week; the old one keeps working 5 more minutes.
    func rotateIfOld() async {
        guard token != nil, baseURL != nil else { return }
        guard let issued = tokenIssuedAt else { tokenIssuedAt = Date(); return }
        guard Date().timeIntervalSince(issued) > 7 * 86400 else { return }
        struct R: Decodable { let token: String }
        if let r: R = try? await json("POST", "/v0/tokens/rotate", body: [:]) {
            token = r.token
            tokenIssuedAt = Date()
        }
    }

    private func delete(_ path: String) async throws {
        let req = try request("DELETE", path)
        let (data, resp) = try await URLSession.shared.data(for: req)
        try check(resp, data)
    }
}

import Foundation

struct Chat: Identifiable, Hashable {
    let id: String
    let title: String
    let preview: String
}

struct Message: Identifiable {
    let id: String
    let text: String
    let mine: Bool
}

/// Goes into a URL path, so digits only.
func isThreadID(_ id: String) -> Bool { !id.isEmpty && id.allSatisfy { $0.isASCII && $0.isNumber } }

enum DiscordError: LocalizedError, Equatable {
    case loggedOut
    case message(String)

    var errorDescription: String? {
        switch self {
        case .loggedOut: "Session ended. Sign in again."
        case .message(let m): m
        }
    }
}

/// The JSON body, or an error for every response that is not a success.
func parseDiscord(_ data: Data, status: Int) throws -> Any {
    let json = (try? JSONSerialization.jsonObject(with: data)) ?? [:]
    if (200..<300).contains(status) { return json }
    if status == 401 { throw DiscordError.loggedOut }
    let body = json as? [String: Any] ?? [:]
    if status == 429 { throw DiscordError.message("Discord is rate limiting. Wait \(Int(body["retry_after"] as? Double ?? 60) + 1) seconds.") }
    if body["captcha_key"] != nil { throw DiscordError.message("Discord wants a captcha. Open the Discord app and send a message there first.") }
    throw DiscordError.message((body["message"] as? String).map { String($0.prefix(200)) } ?? "Discord error (HTTP \(status))")
}

private func name(_ user: [String: Any]?) -> String {
    user?["global_name"] as? String ?? user?["username"] as? String ?? "Unknown"
}

/// Direct messages and group DMs, most recently active first.
func parseChats(_ json: Any) -> [Chat] {
    (json as? [[String: Any]] ?? []).compactMap { c -> (UInt64, Chat)? in
        guard let id = c["id"] as? String, isThreadID(id), let type = c["type"] as? Int, type == 1 || type == 3 else { return nil }
        let people = (c["recipients"] as? [[String: Any]] ?? []).map(name).joined(separator: ", ")
        let title = c["name"] as? String ?? ""
        // IDs carry their time, so the last message's ID is also the sort key.
        return (UInt64(c["last_message_id"] as? String ?? "") ?? 0, Chat(id: id, title: title.isEmpty ? people : title, preview: type == 3 ? "Group" : ""))
    }.sorted { $0.0 > $1.0 }.map(\.1)
}

/// Discord lists newest first; returned oldest first. Group messages start with the sender's name.
func parseDiscordMessages(_ json: Any, me: String, group: Bool) -> [Message] {
    (json as? [[String: Any]] ?? []).compactMap { m in
        guard let id = m["id"] as? String else { return nil }
        let author = m["author"] as? [String: Any]
        let mine = author?["id"] as? String == me
        var text = m["content"] as? String ?? ""
        for u in m["mentions"] as? [[String: Any]] ?? [] {
            guard let uid = u["id"] as? String else { continue }
            text = text.replacingOccurrences(of: "<@\(uid)>", with: "@" + name(u))
        }
        text = text.replacingOccurrences(of: "<a?(:\\w+:)\\d+>", with: "$1", options: .regularExpression) // custom emoji
        let files = (m["attachments"] as? [[String: Any]] ?? []).map { "[" + ($0["filename"] as? String ?? "file") + "]" }
        text = ([text] + files).filter { !$0.isEmpty }.joined(separator: "\n")
        if text.isEmpty { text = "[no text]" } // stickers, calls, embeds
        return Message(id: id, text: group && !mine ? "\(name(author)): \(text)" : text, mine: mine)
    }.reversed()
}

/// A user token starts with the account's ID in base64.
func discordUserID(_ token: String) -> String? {
    var s = String(token.prefix { $0 != "." })
    guard token.filter({ $0 == "." }).count == 2, token.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "._-=".contains($0)) }) else { return nil }
    s += String(repeating: "=", count: (4 - s.count % 4) % 4)
    guard let d = Data(base64Encoded: s), let id = String(data: d, encoding: .utf8), isThreadID(id) else { return nil }
    return id
}

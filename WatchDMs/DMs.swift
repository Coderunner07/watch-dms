import Security
import SwiftUI

/// A redirect could carry the Authorization header to another host, so none are followed.
private final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

@MainActor
final class Discord: ObservableObject {
    @Published private(set) var token = Discord.load()
    private let http = URLSession(configuration: .ephemeral, delegate: NoRedirect(), delegateQueue: nil)
    private static let item: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: "dms.session"]

    private static func load() -> String? {
        var out: CFTypeRef?
        let q = item.merging([kSecReturnData: true]) { a, _ in a }
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    private func store(_ new: String?) {
        SecItemDelete(Self.item as CFDictionary)
        if let new {
            SecItemAdd(Self.item.merging([kSecValueData: Data(new.utf8), kSecAttrAccessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]) { a, _ in a } as CFDictionary, nil)
        }
        token = new
    }

    func signOut() { store(nil) }

    func signIn(_ pasted: String) async throws {
        let new = pasted.trimmingCharacters(in: .whitespacesAndNewlines)
        guard discordUserID(new) != nil else { throw DiscordError.message("That is not a sign-in code.") }
        _ = try await call("users/@me", token: new)
        store(new)
    }

    func chats() async throws -> [Chat] { parseChats(try await call("users/@me/channels")) }

    func messages(_ chat: Chat) async throws -> [Message] {
        parseDiscordMessages(try await call("channels/\(chat.id)/messages?limit=30"), me: token.flatMap(discordUserID) ?? "", group: chat.preview == "Group")
    }

    func send(_ text: String, to chat: Chat) async throws {
        _ = try await call("channels/\(chat.id)/messages", body: ["content": text, "nonce": String(Int64.random(in: 1..<Int64.max)), "tts": false])
    }

    /// One attempt per call, never retried.
    private func call(_ path: String, token override: String? = nil, body: [String: Any]? = nil) async throws -> Any {
        var request = URLRequest(url: URL(string: "https://discord.com/api/v9/" + path)!)
        request.setValue(override ?? token, forHTTPHeaderField: "Authorization")
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, response) = try await http.data(for: request)
        do { return try parseDiscord(data, status: (response as? HTTPURLResponse)?.statusCode ?? 0) }
        catch DiscordError.loggedOut {
            if override == nil { signOut() }
            throw DiscordError.loggedOut
        }
    }
}

struct DMsView: View {
    @StateObject private var discord = Discord()

    var body: some View {
        if discord.token == nil { DMsSignIn(discord: discord) } else { DMsList(discord: discord) }
    }
}

struct DMsSignIn: View {
    let discord: Discord
    @State private var code = ""
    @State private var error: String?
    @State private var busy = false

    var body: some View {
        Form {
            Text("Unofficial client. Discord may permanently ban the account.").font(.footnote)
            Text("Run discord-login on your Mac, then paste the code here with your iPhone's keyboard.").font(.footnote)
            SecureField("Code", text: $code)
            Button("Sign in") {
                busy = true
                Task {
                    defer { busy = false }
                    do { try await discord.signIn(code) } catch { self.error = error.localizedDescription }
                    code = ""
                }
            }
            .disabled(code.isEmpty || busy)
            if let error { Text(error).font(.footnote) }
        }
    }
}

struct DMsList: View {
    let discord: Discord
    @State private var chats: [Chat] = []
    @State private var error: String?
    @State private var loading = true

    var body: some View {
        List {
            if let error { Text(error).font(.footnote) }
            if loading, chats.isEmpty { ProgressView() }
            ForEach(chats) { chat in NavigationLink(chat.title) { DMsChat(discord: discord, chat: chat) } }
            if !loading {
                Button("Refresh") { Task { await load() } }
                Button("Sign out", role: .destructive) { discord.signOut() }
            }
        }
        .navigationTitle("DMs")
        .task { await load() }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do { chats = try await discord.chats(); error = nil }
        catch where Task.isCancelled {}
        catch { self.error = error.localizedDescription }
    }
}

struct DMsChat: View {
    let discord: Discord
    let chat: Chat
    @Environment(\.scenePhase) private var phase
    @State private var messages: [Message] = []
    @State private var draft = ""
    @State private var sending = false
    @State private var error: String?

    var body: some View {
        ScrollViewReader { scroll in
            List {
                ForEach(messages) { m in
                    Text(m.text).font(.footnote)
                        .frame(maxWidth: .infinity, alignment: m.mine ? .trailing : .leading)
                        .listItemTint(m.mine ? .blue : .gray)
                        .accessibilityLabel((m.mine ? "You: " : "") + m.text)
                }
                TextField("Message", text: $draft)
                Button(sending ? "Sending…" : "Send") { Task { await send() } }
                    .disabled(sending || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if let error {
                    Text(error).font(.footnote)
                    Button("Try again") { Task { await load() } }
                }
                Color.clear.frame(height: 1).listRowBackground(Color.clear).id("end")
            }
            .onChange(of: messages.last?.id) { scroll.scrollTo("end") }
        }
        .navigationTitle(chat.title)
        // shortcut: polls the open chat because watchOS blocks the WebSocket Discord pushes over; needs a server for real notifications.
        .task(id: phase) {
            while phase == .active, !Task.isCancelled {
                if error == nil { await load() }
                try? await Task.sleep(for: .seconds(10))
            }
        }
    }

    private func load() async {
        do { messages = try await discord.messages(chat); error = nil }
        catch where Task.isCancelled {}
        catch { self.error = error.localizedDescription }
    }

    private func send() async {
        sending = true
        defer { sending = false }
        do {
            try await discord.send(draft, to: chat)
            draft = ""
            await load()
        } catch { self.error = error.localizedDescription } // the draft stays, nothing is resent
    }
}

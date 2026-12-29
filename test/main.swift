// Host check, not part of the app target. From the repo folder:
//   swiftc WatchDMs/DMsParse.swift test/main.swift -o /tmp/dms-check && /tmp/dms-check
import Foundation

func json(_ s: String) -> Any { try! parseDiscord(Data(s.utf8), status: 200) }
func failure(_ s: String, _ status: Int) -> DiscordError? {
    do { _ = try parseDiscord(Data(s.utf8), status: status); return nil } catch { return error as? DiscordError }
}

let chats = parseChats(json(#"""
[{"id":"1","type":1,"last_message_id":"99","recipients":[{"username":"old"}]},
 {"id":"2","type":3,"last_message_id":"100","name":null,"recipients":[{"username":"a","global_name":"Ann"},{"username":"b"}]},
 {"id":"3","type":0,"name":"server"},{"id":"../x","type":1},{"id":"4","type":1,"last_message_id":null,"recipients":[]}]
"""#))
assert(chats.map(\.id) == ["2", "1", "4"] && chats[0].title == "Ann, b")

let raw = json(#"""
[{"id":"12","author":{"id":"7","username":"me"},"content":""},
 {"id":"11","author":{"id":"8","username":"x"},"content":"hi <@7> <a:wave:55>","mentions":[{"id":"7","username":"me"}],"attachments":[{"filename":"a.png"}]}]
"""#)
let group = parseDiscordMessages(raw, me: "7", group: true)
assert(group.map(\.text) == ["x: hi @me :wave:\n[a.png]", "[no text]"] && group.map(\.mine) == [false, true])
assert(parseDiscordMessages(raw, me: "7", group: false)[0].text.hasPrefix("hi @me"))

assert(failure("{}", 401) == .loggedOut)
assert(failure(#"{"retry_after":4.2}"#, 429) == .message("Discord is rate limiting. Wait 5 seconds."))
assert(failure(#"{"message":"Cannot send"}"#, 403) == .message("Cannot send"))
assert(failure("<html>", 502) == .message("Discord error (HTTP 502)"))

let fake = Data("852892297661906993".utf8).base64EncodedString() + ".abc.d-_f"
assert(discordUserID(fake) == "852892297661906993")
for bad in ["", "hello", "a.b", "a.b.c", fake + "\nX: y"] { assert(discordUserID(bad) == nil, bad) }
print("ok")

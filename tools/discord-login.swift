// Signs in to Discord by QR code and copies the session code for the watch app:
//   swift tools/discord-login.swift
// Runs on the Mac because watchOS apps may not open the WebSocket this needs.
// "--check" stops once Discord accepts the handshake (no account needed).
import AppKit
import CoreImage.CIFilterBuiltins
import CryptoKit

func die(_ s: String) -> Never { print(s); exit(1) }
func b64url(_ d: Data) -> String {
    d.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
}

let key = SecKeyCreateRandomKey([kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeySizeInBits: 2048] as CFDictionary, nil)!
let pkcs1 = SecKeyCopyExternalRepresentation(SecKeyCopyPublicKey(key)!, nil)! as Data
// Discord wants the SubjectPublicKeyInfo form: a fixed header for 2048-bit RSA, then PKCS#1.
let spki = Data([0x30, 0x82, 0x01, 0x22, 0x30, 0x0d, 0x06, 0x09, 0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x01, 0x01, 0x05, 0x00, 0x03, 0x82, 0x01, 0x0f, 0x00]) + pkcs1

func decrypt(_ s: Any?) -> Data {
    guard let s = s as? String, let d = Data(base64Encoded: s),
          let out = SecKeyCreateDecryptedData(key, .rsaEncryptionOAEPSHA256, d as CFData, nil) else { die("Could not read Discord's reply.") }
    return out as Data
}

/// Two modules per character, dark on light, so it scans on any terminal theme.
func printQR(_ text: String) {
    let f = CIFilter.qrCodeGenerator()
    f.message = Data(text.utf8)
    let image = f.outputImage!, n = Int(image.extent.width)
    var px = [UInt8](repeating: 255, count: n * n)
    CIContext().render(image, toBitmap: &px, rowBytes: n, bounds: image.extent, format: .L8, colorSpace: CGColorSpaceCreateDeviceGray())
    func dark(_ x: Int, _ y: Int) -> Bool { x >= 0 && y >= 0 && x < n && y < n && px[y * n + x] < 128 }
    for y in stride(from: -2, to: n + 2, by: 2) {
        let row = (-2..<n + 2).map { x in dark(x, y) ? (dark(x, y + 1) ? "█" : "▀") : (dark(x, y + 1) ? "▄" : " ") }.joined()
        print("\u{1b}[30;107m\(row)\u{1b}[0m")
    }
}

var request = URLRequest(url: URL(string: "wss://remote-auth-gateway.discord.gg/?v=2")!)
request.setValue("https://discord.com", forHTTPHeaderField: "Origin")
let socket = URLSession(configuration: .ephemeral).webSocketTask(with: request)
socket.resume()
func send(_ m: [String: String]) async throws { try await socket.send(.string(String(decoding: JSONSerialization.data(withJSONObject: m), as: UTF8.self))) }

func exchange(_ ticket: String) async throws -> String {
    var r = URLRequest(url: URL(string: "https://discord.com/api/v9/users/@me/remote-auth/login")!)
    r.httpMethod = "POST"
    r.setValue("application/json", forHTTPHeaderField: "Content-Type")
    r.httpBody = try JSONSerialization.data(withJSONObject: ["ticket": ticket])
    let json = try JSONSerialization.jsonObject(with: try await URLSession.shared.data(for: r).0) as? [String: Any] ?? [:]
    if json["captcha_key"] != nil { die("Discord asked for a captcha, so it refused this sign-in. Try again later.") }
    guard let sealed = json["encrypted_token"] else { die("Discord refused: \(json["message"] ?? "unknown reason")") }
    return String(decoding: decrypt(sealed), as: UTF8.self)
}

do {
    while true {
        guard case .string(let s) = try await socket.receive(), let m = try JSONSerialization.jsonObject(with: Data(s.utf8)) as? [String: Any] else { continue }
        switch m["op"] as? String {
        case "hello":
            let every = m["heartbeat_interval"] as? Int ?? 41250
            _ = Task { while true { try await Task.sleep(for: .milliseconds(every)); try await send(["op": "heartbeat"]) } }
            try await send(["op": "init", "encoded_public_key": spki.base64EncodedString()])
        case "nonce_proof":
            try await send(["op": "nonce_proof", "nonce": b64url(decrypt(m["encrypted_nonce"]))])
        case "pending_remote_init":
            let print1 = b64url(Data(SHA256.hash(data: spki)))
            guard m["fingerprint"] as? String == print1 else { die("Fingerprint mismatch: someone may be intercepting this connection.") }
            printQR("https://discord.com/ra/" + print1)
            if CommandLine.arguments.contains("--check") { print("handshake ok"); exit(0) }
            print("In the Discord app on your phone: your profile > Settings > Scan QR Code. You have about 2 minutes.")
        case "pending_ticket":
            print("Scanned. Approve it on your phone.")
        case "cancel":
            die("Cancelled on the phone.")
        case "pending_login":
            let token = try await exchange(m["ticket"] as? String ?? "")
            let board = NSPasteboard.general
            board.clearContents()
            board.setString(token, forType: .string)
            let mine = board.changeCount
            print("Copied. It works like your password: paste it only into the watch app.")
            print("On the watch open DMs, tap Code, and paste with the keyboard that appears on your iPhone.")
            print("Then press Return here to clear the clipboard.")
            _ = readLine()
            if board.changeCount == mine { board.clearContents() }
            exit(0)
        default: break
        }
    }
} catch { die("Connection closed: \(error.localizedDescription). Run it again for a new code.") }

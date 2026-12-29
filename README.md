# Watch DMs

Discord direct messages on the Apple Watch.

> **Account risk.** This signs in through a private interface. That breaks Discord's terms, and Discord may lock or permanently ban the account you use.

Unofficial and not affiliated with Discord.

## Status

It compiles and passes its parser tests, but has not run on a real watch or with a real account yet.

## Sign in

The watch cannot scan or show a Discord login itself, so sign in from the Mac: `swift tools/discord-login.swift`. It shows a QR code for the Discord app on your phone and copies a session code for the watch. Treat that code like your password. The watch keeps it in its keychain.

## Build

Open `WatchDMs.xcodeproj` in Xcode, pick your own signing team and run it on your watch (watchOS 10 or later).

The check in `test/` starts with the command that runs it.

Related: [tubo](https://github.com/Coderunner07/tubo) (YouTube), [burrow](https://github.com/Coderunner07/burrow) (Reddit), [watch-clips](https://github.com/Coderunner07/watch-clips) (TikTok), [watch-dms](https://github.com/Coderunner07/watch-dms) (Discord).

## License

GPL-3.0, see [LICENSE](LICENSE).

Written with Claude Code.

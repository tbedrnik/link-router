# AGENTS.md

Guidance for coding agents working on Link Router.

## What this is

A macOS 14+ menu bar app (`LSUIElement`) that registers as the default handler for `http`, `https` and `mailto`. Each incoming URL is matched against rules in `~/.config/link-router/config.json`. A match opens the link in a specific browser or Chrome profile. Otherwise a SwiftUI picker is shown in a floating `NSPanel`.

It's a Swift Package with no dependencies. `build.sh` wraps the executable in an `.app` bundle by hand: there's no Xcode project.

## Layout

| File | Responsibility |
|---|---|
| `Sources/LinkRouter/main.swift` | CLI debug flags (`--match`, `--profiles`, `--compose`), then starts `NSApplication` |
| `Sources/LinkRouter/App.swift` | `AppDelegate`: Apple Event URL handler, routing decision, `link-router://` commands, global hotkey setup, menu bar menu |
| `Sources/LinkRouter/Config.swift` | `Config` / `Rule` / `Target` / `MailAccount` models, `Pattern` matching, `ConfigStore` (load, append rule, starter config) |
| `Sources/LinkRouter/Browsers.swift` | Chrome profile discovery and cache, list of other known browsers, `Launcher` (builds the launch args) |
| `Sources/LinkRouter/Picker.swift` | Link picker (also the no-link "new window" mode): model, panel, key handling, building a rule by clicking URL segments, card views |
| `Sources/LinkRouter/HotKey.swift` | Parses the config's `hotkey` string and registers it with Carbon's `RegisterEventHotKey` |
| `Sources/LinkRouter/Mail.swift` | `mailto:` parsing, compose URL templating, mail picker |
| `Info.plist` | Bundle ID `cz.bedrnik.LinkRouter`, URL schemes (`http`, `https`, `mailto`, `link-router`), `LSUIElement`, Apple Events usage string |
| `build.sh` | Release build, assembles `build/Link Router.app`, ad-hoc signs it; `--install` copies to `~/Applications` and restarts |

## Build and check

```sh
swift build                 # fast compile check; do this after every change
./build.sh                  # full .app into ./build
./build.sh --install        # replaces and restarts the user's running copy: ask first
```

There are no tests. Check routing logic through the CLI flags against the built binary. They read the real user config:

```sh
.build/debug/LinkRouter --match 'https://github.com/org/repo' [--source com.tinyspeck.slackmacgap]
.build/debug/LinkRouter --compose 'mailto:a@b.c?subject=Hi'
.build/debug/LinkRouter --profiles
```

UI changes (picker layout, keys) can only be verified by running the app and clicking a link. Say so instead of claiming they work.

Logs: `log stream --predicate 'subsystem == "cz.bedrnik.LinkRouter"'`.

## Things that are easy to break

- **Ad-hoc signing is deliberate.** macOS rejects the "access data from other apps" grant for self-signed apps. Don't "fix" signing in `build.sh` without reading the comment there.
- **The Chrome profile cache comes first.** Reading Chrome's `Local State` triggers a TCC prompt or a "data access blocked" notification. `ChromeProfiles.load()` uses `profiles-cache.json` and only rereads Chrome when there's no cache, when `refresh` is set, or when `resolve` can't find a profile. Don't add reads of Chrome's data on hot paths.
- **Chrome ignores unknown `--profile-directory` values** and the link silently vanishes. That's why `Launcher` resolves the profile first and shows an alert on failure.
- **Opening with arguments uses `createsNewApplicationInstance`**, which works like `open -na`. The running browser receives the args through its single-instance handoff. Plain `open` with a URL can't pass flags.
- **The URL handler is registered in `applicationWillFinishLaunching`** so the URL that cold-launches the app isn't lost.
- **`ConfigStore.append` edits the JSON as an untyped dictionary** to keep keys the user added by hand. Don't round-trip through `Config`.
- **The config is reread on every link.** No caching or file watching is needed. The exception is `hotkey`, which is registered once at launch.
- **A new window is `Launcher.open(nil, …)`.** Chromium browsers get `--new-window`, Firefox an empty handoff, and a running Safari an Apple Event (`NSAppleEventsUsageDescription` must stay in `Info.plist` or macOS refuses it).
- **The global hotkey uses Carbon on purpose.** `RegisterEventHotKey` needs no Accessibility permission, unlike an `NSEvent` global monitor.
- Picker key handling uses raw `keyCode`s (US layout positions). The `digitKeys` map lives in `Picker.swift`.

## Conventions

- Match the existing style: small types, `enum` namespaces for stateless helpers, short doc comments that explain *why*, no third-party packages.
- Keep it compiling with `swift-tools-version:5.9` and running on macOS 14.
- User-facing errors go through `NSAlert`. Diagnostics go through `log` (`os.Logger`), with `privacy: .public` on values that are useful to see.
- When you change config keys, picker keys, menu items or CLI flags, update `README.md` in the same change. It's the user documentation.

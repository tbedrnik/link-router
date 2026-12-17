# Link Router

**Open every link in the right browser and Chrome profile, automatically.**

If you juggle several Chrome profiles (work, personal, a client or two), you know the pain: you click a link in Slack and it opens in whichever profile you used last. Magic sign-in links get burned in the wrong account, and you end up copying URLs between windows.

Link Router is a tiny macOS menu bar app that pretends to be your default browser. When you click a link anywhere:

- **If it matches one of your rules**, it opens straight in the browser and profile you picked. No prompt.
- **If it doesn't**, you get a picker that looks like Chrome's own profile screen. Press `1`–`9` and you're done.

It does the same for `mailto:` links, so "email us" buttons open the webmail you want instead of Apple Mail.

## Features

- Routes links by domain, URL path, regex, or the app you clicked them in (e.g. "Google Meet links from Slack open in my Work profile").
- A keyboard-first picker for all your Chrome profiles, Chrome Guest, and any other installed browser: Safari, Firefox, Firefox Developer Edition, Brave, Edge.
- Open any choice in an incognito or private window with `⇧`.
- Build a rule right from the picker by clicking the parts of the URL you want it to match.
- Open a new window in any profile or browser without a link, from a global shortcut or from Raycast.
- One plain JSON config file. Changes apply on the next link, with no restart.
- No dependencies and no network access. About 1,500 lines of Swift.

## Requirements

- macOS 14 (Sonoma) or later
- Xcode Command Line Tools, for the Swift compiler (`xcode-select --install`)

## Install

There's no prebuilt download yet. You build it yourself, which takes about a minute:

```sh
git clone https://github.com/tbedrnik/link-router.git
cd link-router
./build.sh --install
```

That builds `Link Router.app`, copies it to `~/Applications`, and starts it. A ⑂ icon appears in the menu bar.

Then, from that menu:

1. Choose **Set as Default Browser** and confirm the macOS prompt.
2. Optionally, choose **Set as Default Email App** to route `mailto:` links too.
3. Optionally, turn on **Launch at Login**.

The first time Link Router reads your Chrome profiles, macOS asks whether it may access data from other apps. Allow it. Full Disk Access is not needed.

To update later, run `git pull && ./build.sh --install`.

## The picker

| Key | Action |
|---|---|
| `1`–`9` | Open in that profile or browser |
| `⇧1`–`⇧9`, or the 👓 button on a card | Open in an incognito or private window |
| `G` | Open in Chrome Guest mode |
| `R` | Toggle **Always open…**, which saves a rule for this link |
| `⌘C` | Copy the URL |
| `esc` | Cancel |

**Saving a rule from the picker:** click parts of the URL at the top. Click a host label (`mail`, `google`, `com`) to match that domain and its subdomains. Click a path segment to match everything under it. Or type the pattern into the field. Then pick where it should open, and the rule is saved to your config.

**Other tricks:**

- Hold `⌥` while clicking a link to get the picker even when a rule matches.
- **Open Link from Clipboard** in the menu shows the picker for a URL (or email address) you've copied.

## New window without a link

The same picker can open an empty new window in a profile or browser. Open it with **New Window…** in the menu, with a global shortcut, or with a `link-router://` URL from Raycast or any other launcher. Keys: `1`–`9`, `⇧` for private, `G` for guest, `esc` to cancel.

**Global shortcut.** Add `hotkey` to the config, then restart Link Router (quit it from the menu and open it again). The shortcut is read only at launch:

```json
"hotkey": "ctrl+opt+cmd+n"
```

Modifiers are `cmd`, `ctrl`, `opt` and `shift`. The key is a letter, digit, punctuation key, `space`, `return`, `tab` or `f1`–`f12`, by its position on a US keyboard. macOS doesn't allow shortcuts whose only modifiers are `opt` or `opt+shift`.

**URLs.** Opening these URLs (e.g. `open 'link-router://new?profile=Work'`) triggers Link Router:

| URL | Opens |
|---|---|
| `link-router://new` | The new-window picker |
| `link-router://new?profile=Work` | A new window in the Chrome profile `Work` (display name or directory) |
| `link-router://new?profile=Work&private` | A new Incognito window in that profile |
| `link-router://new?guest` | A new Chrome Guest window |
| `link-router://new?app=org.mozilla.firefox` | A new window in another browser, by bundle ID. Add `&private` for a private window. |

**Raycast.** Run **Create Quicklink**, give it a name such as "Chrome: Work", and use one of the URLs above as the link. You can then search for it, or assign it an alias or hotkey in Raycast Settings → Extensions → Quicklinks. Make one per profile, plus one for `link-router://new` to get the picker. With `link-router://new?profile={argument name="Profile"}`, a single quicklink asks you for the profile name.

Safari has no command-line flag for a new window, so Link Router asks it over Apple Events. The first time, macOS asks whether Link Router may control Safari. As with Chrome's data, it asks again after each rebuild.

## Rules

Rules live in `~/.config/link-router/config.json`. Open it with **Edit Rules…** in the menu. The file is reread on every link, so changes apply immediately. The first matching rule wins.

```json
{
  "defaultTarget": null,
  "hiddenApps": ["com.microsoft.edgemac"],
  "rules": [
    { "match": "mycompany.com", "target": { "app": "com.google.Chrome", "profile": "Work" } },
    { "match": "github.com/mycompany/*", "target": { "app": "com.google.Chrome", "profile": "Work" } },
    { "match": "meet.google.com", "sourceApp": "com.tinyspeck.slackmacgap", "target": { "app": "com.google.Chrome", "profile": "Work" } },
    { "match": "youtube.com", "target": { "app": "com.apple.Safari" } },
    { "match": "re:^https?://localhost:\\d+/", "target": { "app": "org.mozilla.firefoxdeveloperedition", "private": true } }
  ]
}
```

| Key | Meaning |
|---|---|
| `match` | What to match. A **host** such as `mycompany.com` also matches its subdomains and ignores `www.`. A **host + path glob** such as `github.com/mycompany/*` uses `*` as a wildcard. A **regex** on the full URL starts with `re:`. |
| `sourceApp` | Optional. Only apply the rule to links clicked in this app (bundle ID). |
| `target.app` | Bundle ID of the browser to open (see below). |
| `target.profile` | Chrome profile, by its display name (`"Work"`) or directory (`"Profile 2"`). |
| `target.private` | `true` opens an incognito or private window. |
| `target.guest` | `true` opens a Chrome Guest window. |
| `defaultTarget` | Where links go when no rule matches. Leave it `null` to always show the picker. |
| `hiddenApps` | Bundle IDs of browsers to leave out of the picker. |
| `hotkey` | Global shortcut for the new-window picker, such as `"ctrl+opt+cmd+n"`. See [New window without a link](#new-window-without-a-link). |

**Common bundle IDs:**

| App | Bundle ID |
|---|---|
| Chrome | `com.google.Chrome` |
| Safari | `com.apple.Safari` |
| Firefox | `org.mozilla.firefox` |
| Firefox Developer Edition | `org.mozilla.firefoxdeveloperedition` |
| Brave | `com.brave.Browser` |
| Edge | `com.microsoft.edgemac` |
| Slack | `com.tinyspeck.slackmacgap` |

To find any app's bundle ID, run `osascript -e 'id of app "Slack"'`.

### Testing a rule

You can ask Link Router where a URL would go without clicking anything:

```sh
LR="$HOME/Applications/Link Router.app/Contents/MacOS/LinkRouter"
"$LR" --match 'https://app.mycompany.com/x'
"$LR" --match 'https://meet.google.com/abc' --source com.tinyspeck.slackmacgap
"$LR" --profiles   # list Chrome profiles as Link Router sees them
```

## Email links

Once Link Router is the default email app, each `mailto:` link shows a picker of the webmails listed under `mail` in the config:

```json
"mail": [
  { "name": "Work Gmail", "target": { "app": "com.google.Chrome", "profile": "Work" },
    "compose": "https://mail.google.com/mail/?view=cm&fs=1&to={to}&cc={cc}&bcc={bcc}&su={subject}&body={body}" },
  { "name": "Outlook", "target": { "app": "com.google.Chrome", "profile": "Personal" },
    "compose": "https://outlook.live.com/mail/0/deeplink/compose?to={to}&subject={subject}&body={body}" },
  { "name": "Other webmail", "subtitle": "copies the address", "copyAddress": true,
    "target": { "app": "com.apple.Safari" }, "compose": "https://webmail.example.com/" }
]
```

| Key | Meaning |
|---|---|
| `compose` | The URL to open. `{to}`, `{cc}`, `{bcc}`, `{subject}` and `{body}` are replaced with the link's fields, and `{mailto}` with the whole link. All are URL-encoded. |
| `copyAddress` | Also copy the recipients to the clipboard. Useful for webmails whose compose URL can't take them. |
| `subtitle` | The line under the name. Defaults to the Chrome profile's email. |

Keys: `1`–`9` compose, `⌘C` copy the address, `esc` cancel. Test it with `"$LR" --compose 'mailto:someone@example.com?subject=Hi'`.

## Troubleshooting

**"Can't find the Chrome profile" or "data access blocked".** Link Router caches your Chrome profiles in `~/.config/link-router/profiles-cache.json`, so it only needs to read Chrome's data now and then. After you add or rename a Chrome profile, choose **Reload Chrome Profiles** in the menu and allow access. If macOS doesn't ask, reset the permission and try again:

```sh
tccutil reset SystemPolicyAppDataDetailed cz.bedrnik.LinkRouter
```

**macOS keeps asking for permission after every update.** This is expected. The app is signed ad-hoc (there's no paid Apple developer certificate), so macOS treats each build as a new app. Thanks to the profile cache, routing keeps working anyway. You only need to grant access again when you reload profiles.

**Nothing happens when I click a link.** Make sure Link Router is still running (⑂ in the menu bar) and is the default browser in System Settings → Desktop & Dock → Default web browser. For details, watch the logs:

```sh
log stream --predicate 'subsystem == "cz.bedrnik.LinkRouter"'
```

## Uninstall

1. Pick another default browser in System Settings → Desktop & Dock.
2. Quit Link Router from its menu.
3. Delete `~/Applications/Link Router.app`, and `~/.config/link-router` if you want to remove your rules too.

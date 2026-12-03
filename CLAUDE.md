# Hashtag

macOS 26+ Markdown reader/editor. Native SwiftUI + AppKit shell; one `WKWebView` per window renders the document.

## Layout
- `Hashtag/App` – app entry, menus (`HashtagCommands`), `AppController` (windows, open routing, session restore), `DebugSnapshot` (DEBUG only).
- `Hashtag/Model/Remote.swift` – `RemoteDocs`: Markdown fetched from the web (cache in `~/Library/Caches/com.danleach.hashtag/Remote`) and text shared from other apps (`~/Library/Application Support/Hashtag/Shared`). Treats servers as hostile: https and public hosts only (the name is looked up and checked before connecting and on every redirect; the address actually connected to is checked afterwards, so an answer from a private address is thrown away, but by then the request has been sent), paths checked to stay in the cache, sizes capped, downloads quarantined. Where each file came from and what was downloaded (a digest, to tell edited copies) is in `Remote.json` beside the cache, not on the files.
- `Hashtag/Model` – `Workspace` (per-window state: folder, file, text, live reload, history, search), `Files.swift` (tree scan, folder search, FSEvents watcher, recents, scroll memory), `FolderIndex` (titles, tags, headings and links per file: Tags tab, link check, graph, palette), `AppSettings`.
- `Hashtag/Views` – sidebar, detail/toolbar, editor (TextKit 1 `NSTextView` + regex highlighter), settings.
- `Hashtag/Web/Renderer.swift` – web view bridge, `hashtag-app:` (bundle) and `hashtag-file:` (local files) URL schemes. With "Load remote images" off, a WebKit content rule (`WebBlock`) refuses every web load the page makes; the sanitiser in `reader.js` is the second layer, not the only one. Keep it that way: privacy must not depend on the sanitiser catching everything.
- `web/src` – renderer source (markdown-it + plugins, design-system CSS). **Built output in `Hashtag/Resources/web` is committed**; run `cd web && npm run build` after editing `web/src`.
- `HashtagQuickLook` – Finder space-bar previews: `web/src/quicklook.js` (built into `HashtagQuickLook/Resources` with the same CSS) runs in a JSContext, since Quick Look shows HTML with scripts off.
- `HashtagShare` – Share menu extension (sandboxed, Swift 5). Hands a link, file path or text to the app over the private pasteboard `com.danleach.hashtag.share` plus `hashtag://open?pasteboard=1&token=<one-time token>`.
- `docs/Guide.md`, `CHANGELOG.md`, `LICENSE`, `ACKNOWLEDGEMENTS.md` – copied into `Hashtag/Resources/web/docs` by `web/build.mjs` (with a generated `Third-Party Licences.md`: the packages esbuild bundled plus Mermaid's dependencies, and `web/licences/*.txt` for code that ships without a package of its own) so Help and About open them in the app, read only. Update the guide and changelog when behaviour changes, then rebuild `web`.
- `HashtagTests` – unit tests (Swift Testing).
- `project.yml` – XcodeGen spec. Run `xcodegen generate` after adding/removing Swift files.

## Links from outside
`AppController.openScheme` handles `hashtag://open?path=|url=|text=|heading=` (and the short forms). Any web page can send these, so a fetch, a folder or saved text asks first; only Markdown and text files open without asking, and anything else is refused. `?pasteboard=1&token=…` is the Share extension's hand-off: taken only when the link names the token the extension left on the pasteboard (a web page can't know it) and the time stamp is fresh, and trusted only when the link came from the extension; otherwise the same ask-first rules apply. A cached download named by an outside link also asks first, because opening it fetches its pictures. So does a file that carries macOS's download mark (quarantine): the page that sent the link may have just saved it. Keep it that way when adding parameters.

## Sandbox (App Store)
Release builds run in the App Store sandbox (`Hashtag/Hashtag.entitlements`, set for Release only in `project.yml`); Debug builds and tests don't, so the tests and the snapshot hooks can reach any file. `Hashtag/Model/Access.swift` keeps a security-scoped bookmark for each file or folder the user opens and asks with an Open panel (`Access.ensure`) for anywhere else; any new way of reaching a file the user didn't just open must go through `Access.ensure`. Under the sandbox `NSHomeDirectory()` is the container: use `Paths.home` / `Paths.expandingTilde` for the user's own home. To try the sandbox without the App Store, build Debug with `CODE_SIGN_ENTITLEMENTS=Hashtag/Hashtag.entitlements` and launch with `open -a … --env HASHTAG_SNAPSHOT=<container>/tmp/x.png <path>` (a path given with `open` is granted; one given on the command line isn't).

## Conventions
- Keep it lightweight: heavy assets (highlight.js, KaTeX, Mermaid) load lazily from `reader.js`. Don't add dependencies to the core bundle without a reason.
- Design tokens live at the top of `web/src/reader.css`; native UI uses system materials and the accent colour.
- Swift 6 with MainActor default isolation; background work must be `nonisolated`/`@concurrent`.
- Release builds are sandboxed for the Mac App Store (see Sandbox above); local builds are ad-hoc signed.

## Tests
- `cd web && npm test`: slug (heading id) rules, the Quick Look sanitiser and the front matter size cap.
- `xcodebuild … -scheme Hashtag test`: `HashtagTests` (Swift Testing) for file reading and encodings, symlink-safe saving, paths, folder scans, the editor highlighter, the folder index parser, fuzzy matching, and remote paths and hosts (including the path-escape cases). The `Reader…` suites load the real reader page in a web view with no window (`ReaderPage`) and test its own code there: the sanitiser against hostile HTML (`window.hashtag.clean`), Copy As, link previews, folds and the current section. Add to them when changing `web/src/reader.js`; a message the page posts can be watched with `window.hashtag.tap`. The test host app opens no windows.

## Checking UI without the screen
Debug builds: `HASHTAG_SNAPSHOT=/tmp/x.png HASHTAG_SNAPSHOT_QUIT=1 <app>/Contents/MacOS/Hashtag <file-or-folder>` writes a window snapshot. Optional `HASHTAG_MODE`, `HASHTAG_TAB`, `HASHTAG_FIND`, `HASHTAG_FOLDER_SEARCH`, `HASHTAG_EXPORT_PDF`, `HASHTAG_SNAPSHOT_DELAY`, `HASHTAG_PALETTE=<query>` (opens ⌘K with that typed), `HASHTAG_GRAPH=/x.png` (snapshots the graph window), `HASHTAG_SNAPSHOT_WHATSNEW=/x.png` (the What's New window for this version), `HASHTAG_MENU_CHECK=1` (logs the File menu and presses ⌘W through it), and `HASHTAG_JS` (a script run in the page first, e.g. to hover a link or fold a section; its return value is logged). JS errors are logged as `Hashtag page:` lines.

## Releasing to the Mac App Store
`scripts/appstore.sh` archives the sandboxed Release build, signs it for App Store distribution (automatic signing with the team's API key) and makes `build/appstore/Hashtag.pkg`; `--upload` sends it to App Store Connect. Private details (team id, API key) live in `~/.hashtag-release/apple.env`, never in the repo. Each upload gets a new build number (the UTC time); the version is `MARKETING_VERSION` in `project.yml`. Give each new version a `## <version>` section in `CHANGELOG.md` (with `### ` groups of `- ` items): after an update the app shows it once in a What's New window (`WhatsNewView.swift`), and shows nothing if the section is missing. Updates go through the App Store only: no updater in the app.

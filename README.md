# Hashtag

[![Tests](https://github.com/danleach-glitch/hashtag/actions/workflows/ci.yml/badge.svg)](https://github.com/danleach-glitch/hashtag/actions/workflows/ci.yml)

A light, fast Markdown reader and editor for macOS 26 and later. Built for reading first: open a file or a whole folder and get a clean page that stays up to date while other apps, or an AI agent, write to it.

**[Read the guide](docs/Guide.md)** for everything it does. In the app it's under Help → Hashtag Guide (⌘?). It opens by itself the first time you start Hashtag, and Help → Sample Folder has a few linked notes to try things on.

![Hashtag in dark mode showing a roadmap note with a table and a Mermaid flowchart, with the folder in the sidebar](docs/images/screenshot.png)

## Get Hashtag

Hashtag is coming soon to the Mac App Store. It needs macOS 26 or later. You can also [build it yourself](#build).

## What it does

**Reading**
- CommonMark and GitHub Flavored Markdown: tables, task lists, strikethrough, footnotes, alerts
- Code blocks coloured in about 190 languages, with a Copy button
- Mermaid diagrams and KaTeX maths, loaded only when a document uses them
- YAML front matter shown as a card
- Reading time, a progress bar, collapsible sections, hover previews of linked files, an image viewer
- Reopens the windows you had last time, each where you stopped reading
- Light and dark appearance, three fonts, text size, line width, Focus Mode
- Live reload when the file changes on disk

**Finding your way**
- ⌘K jumps to any file or heading in the folder with a few letters
- Find in the document (⌘F) and search the whole folder (⇧⌘F)
- Contents outline, back and forward, links between Markdown files

**Organising a folder**
- File tree with favourites and recent files
- Tags from front matter
- Link Check: dead links, missing images, `#section` links that go nowhere
- A graph of how the files link together

**Opening from anywhere**
- GitHub, GitLab, gist or any Markdown link (⌘L); a GitHub repository opens its README, and links between its files keep working
- Share menu and Services from other apps, Quick Look in Finder (press Space)
- `hashtag://open?path=…` (optionally `&heading=…`) and `?url=…` links for scripts and agents
- Make Default in Settings to open `.md` files from Finder

**Editing and sharing**
- Edit and Split views (⌘1 Preview, ⌘2 Split, ⌘3 Edit) with Markdown colouring
- Export to PDF or HTML, print
- Copy as rich text, plain text, Markdown, or a link to the section you're reading

## Shortcuts

| | |
| --- | --- |
| ⌘O / ⌘L | Open a file or folder / a web link |
| ⌘1 ⌘2 ⌘3 | Preview, Split, Edit |
| ⌥⌘1 … ⌥⌘5 | Sidebar: Files, Contents, Tags, Link Check, Search |
| ⌘K | Go to file or heading |
| ⌘F / ⇧⌘F | Find in document / in folder |
| ⌘[ ⌘] | Back, forward |
| ⌥⌘G | Graph |
| ⇧⌘D | Focus Mode |
| ⌥⌘← ⌥⌘→ | Collapse / expand all sections |
| ⌘D | Favourite |
| ⌥⌘C / ⌃⌘C | Copy as rich text / copy a link to this section |
| ⇧⌘E | Export as PDF |

The [guide](docs/Guide.md#keyboard-shortcuts) has the full list.

## Privacy and safety

A Markdown file is treated as untrusted input: nothing in a document can run script, navigate, or launch a program. Hashtag has no account and no analytics. It uses the network only to fetch a link you ask it to open and, unless you turn them off, remote images; with them off, WebKit itself refuses every web request a page makes. Web fetches are https-only, limited to public hosts, size-capped and quarantined. Links from outside (`hashtag://`) ask before they download or open a folder.

It runs in the App Store sandbox: it reads only the files and folders you open or allow, remembers them between launches, and asks with an Open panel for anywhere else.

## Feedback and help

- **Something wrong?** [Report a problem](https://github.com/danleach-glitch/hashtag/issues/new/choose) (in the app: Help → Report a Problem).
- **An idea or a question?** Start a [discussion](https://github.com/danleach-glitch/hashtag/discussions). Ideas that take shape become issues.
- **A security problem?** Report it privately: see [SECURITY.md](SECURITY.md).
- **Want to help build it?** See [CONTRIBUTING.md](CONTRIBUTING.md).

## Build

Needs Xcode 26 and Node 22 or later. The Xcode project is generated from `project.yml` by XcodeGen and committed; regenerate it after adding or removing files.

```sh
brew install xcodegen                      # once
(cd web && npm ci && npm run build)        # renderer → Hashtag/Resources/web
xcodegen generate
open Hashtag.xcodeproj
```

Tests:

```sh
(cd web && npm test)
xcodebuild -project Hashtag.xcodeproj -scheme Hashtag -destination 'platform=macOS' test
```

Both run on every pull request.

Release builds run in the App Store sandbox; Debug builds and the tests don't, so they can reach any file (the contributor notes in [CLAUDE.md](CLAUDE.md) show how to try the sandbox from Debug). Local builds are ad-hoc signed; `scripts/appstore.sh` builds, signs and uploads the App Store version. The built renderer in `Hashtag/Resources/web` is committed, so the app builds without Node; rebuild it after changing `web/src`.

## Project layout

| Path | What's there |
| --- | --- |
| `Hashtag/` | The app: SwiftUI and AppKit shell, one web view per window for the page |
| `web/` | The renderer (markdown-it and plugins, the stylesheet), bundled with esbuild |
| `HashtagQuickLook/` | Finder previews |
| `HashtagShare/` | Share menu extension |
| `HashtagTests/`, `web/test/` | Tests |
| `docs/Guide.md` | The user guide (also bundled into the app) |
| `docs/Sample Folder/` | Example notes bundled into the app (Help → Sample Folder) |

## Licence

MIT. See [LICENSE](LICENSE). Hashtag is built on open-source projects listed in [ACKNOWLEDGEMENTS.md](ACKNOWLEDGEMENTS.md); the full licence texts of everything bundled ship inside the app (About Hashtag → Third-Party Licences).

See [CHANGELOG.md](CHANGELOG.md) for what's new.

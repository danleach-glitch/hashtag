---
title: Hashtag Guide
tags: [guide, help]
---

# Hashtag Guide

Hashtag is a light, fast Markdown reader and editor for macOS. It is built for reading first: open a file or a whole folder, and Hashtag shows it as a clean page, keeps it up to date while other apps (or an AI agent) write to it, and helps you find your way around.

This guide covers everything the app does. Open it any time from **Help → Hashtag Guide** (⌘?).

> [!TIP]
> Press **⌘K** and type a few letters of any heading in this guide to jump straight to it.

## Getting started

### Opening things

| To open | Do this |
| --- | --- |
| A file or folder | **File → Open…** (⌘O), or drag it onto the window or the Dock icon |
| A recent file or folder | **File → Open Recent**, or pick one on the Welcome screen |
| A Markdown file on the web | **File → Open Location…** (⌘L) and paste the link |
| Another window | **File → New Window** (⌘N) |

Opening a **folder** gives you the sidebar: every Markdown file in it, its tags, a link check and folder-wide search. If the folder has a `README.md` or `index.md`, that opens first.

Opening a **single file** shows just that file. The sidebar offers to open the folder it lives in.

Hashtag reopens the windows you had last time.

### Folders Hashtag may read

Like every app from the App Store, Hashtag can only read files and folders you give it: the ones you open, drag in or pick in an Open panel. It remembers them, so your windows, recent files and favourites come back after a restart.

When it needs a place you haven't given it (a link to a file in another folder, a recent file from before, a `hashtag://` link from another app) it shows an Open panel at that folder. Click **Allow** to let it read the folder, or **Cancel**.

A **single file** opened on its own can't show pictures or follow links next to it until you allow its folder: a bar above the document offers **Allow Folder…**. Opening the folder instead does the same. The same bar appears when a document shows pictures from another folder you haven't allowed.

### Making Hashtag the default

**Settings → General → Make Default** sets Hashtag as the app that opens `.md` files when you double-click them in Finder.

### The window

- **Sidebar** (left): five tabs: Files, Contents, Tags, Link Check and Search.
- **Toolbar**: Back and Forward, the Preview / Split / Edit switch, Find, and the Share menu.
- **Document**: the page itself.

Hide or show the sidebar with the sidebar button at the left of the toolbar.

## Reading

### Preview, Split and Edit

| Mode | Shortcut | What you see |
| --- | --- | --- |
| Preview | ⌘1 | The rendered page |
| Split | ⌘2 | Source on the left, page on the right, scrolling together |
| Edit | ⌘3 | The Markdown source only |

### Appearance

**Settings → Reading** (⌘,) sets:

- **Appearance**: System, Light or Dark.
- **Font**: Sans, Serif or Mono, and its size.
- **Line Width**: Narrow, Medium, Wide or Full.

From the keyboard: **⌘+** bigger, **⌘−** smaller, **⌘0** back to the standard size. Text size, appearance and line width are also in the **View** menu; the font is only in Settings.

### Focus Mode

**View → Focus Mode** (⇧⌘D) hides the sidebar and the toolbar. While the pointer rests on a paragraph, the others dim. Press ⇧⌘D again, or Esc, to leave.

### Reading aids

Each of these can be switched off in **Settings → Reading → Reading aids**.

- **Reading time and word count** sit at the top of every document.
- **Progress bar**: a thin line under the toolbar shows how far through you are.
- **Reopen files where you left off**: reopen a file and Hashtag returns to the place you stopped reading.
- **Preview linked files**: rest the pointer on a link to another Markdown file (or reach it with Tab) and a card shows the start of that file, or of the section the link points to. Click the card to open it. The card stays while the file you're reading is being rewritten.

### Collapsing sections

Move the pointer over a heading and a small arrow appears beside it. Click it to fold that section away; click again to bring it back.

- **View → Collapse All Sections** (⌥⌘←) folds everything under the title.
- **View → Expand All Sections** (⌥⌘→) opens it all again.

Find, links and the Contents list open a folded section automatically when they need to show you something inside it. Printing and exporting always include everything.

### Images

Click a picture to see it larger. Click it again for actual size; click outside it or press Esc to close. With the keyboard: Tab to the picture and press Return. Small pictures such as icons and badges are left alone.

### Finding text

- **⌘F** finds in the open document. **⌘G** and **⇧⌘G** step through the matches.
- **⇧⌘F** searches every Markdown file in the folder and lists the matching lines in the sidebar. Click a result to go to it.

### Getting around

| To | Use |
| --- | --- |
| Jump to any file or heading | **Go → Go to File or Heading…** (⌘K) |
| Go back or forward | **⌘[** and **⌘]**, or the toolbar arrows |
| See this document's outline | The **Contents** tab (⌥⌘2) |
| Follow a link | Click it. Links to other Markdown files open in the same window |

**⌘K** is the fastest way around. Type a few letters, in order, of a file name, a title or a heading anywhere in the folder: `qf` finds "Quadratic formula". Before you type, it lists this document's headings and the files you opened recently. Arrow keys choose; Return opens.

## Organising a folder

### Files

The **Files** tab (⌥⌘1) shows the folder's Markdown files as a tree. Folders with no Markdown inside are left out.

- **Favourites**: hover a file and click the star, or use **File → Add to Favourites** (⌘D). Favourites stay at the top of the list.
- **Recent**: the last few files you opened in this folder.
- Right-click any file for **Reveal in Finder** and **Copy Path**.

Favourites and recents are remembered per folder.

### Tags

Add tags to a file's front matter and the **Tags** tab (⌥⌘3) groups the whole folder by them:

```yaml
---
title: Launch plan
tags: [planning, q1]
---
```

`tags`, `tag` and `keywords` all work, written as a list in brackets, a comma-separated line, or one per line with dashes.

### Link Check

The **Link Check** tab (⌥⌘4) reads every file in the folder and lists:

- links to files that don't exist,
- images that are missing,
- `#section` links that match no heading.

Click a problem to go to the line. The list updates as files change. Web links (`https://…`) aren't checked.

### Graph

**Go → Show Graph** (⌥⌘G) draws the folder as a map: each file is a dot, each link between two files a line. The file you're reading is highlighted. The **?** button in the corner lists the controls:

- Click a dot to open that file. Drag one to rearrange.
- Drag the background, or scroll, to pan.
- Pinch, ⌘-scroll, turn a mouse wheel, or press **⌘+** and **⌘−** to zoom. **⌘0**, or the button in the corner, fits everything.
- Arrow keys move between files; Return opens the selected one; Esc lets go of it.

## Editing

Hashtag's editor is deliberately simple: Markdown source with syntax colouring, in **Edit** (⌘3) or **Split** (⌘2).

- **⌘S** saves. The window's title shows "Edited" until you do.
- **File → Revert to Saved** reads the file from disk again. If you have unsaved changes it asks first, since they would be lost.
- The file keeps its original text encoding, and saving through a symlink updates the real file without breaking the link.
- **Settings → Editor** sets the editor's font size.

### Live reload

When a file changes on disk, the page updates by itself and keeps your place. This is what makes Hashtag useful beside an AI agent or a script that writes Markdown: leave the document open and watch it grow.

If the file changes on disk **while you have unsaved edits**, Hashtag doesn't overwrite either version. A banner offers to keep yours or load the new one.

## Opening from anywhere

### Web links

**File → Open Location…** (⌘L) takes:

- a GitHub file page (`github.com/owner/repo/blob/main/docs/guide.md`),
- a GitHub repository (its README opens),
- a gist, a GitLab file page,
- or any address that serves a Markdown file.

Hashtag downloads the file, shows it, and fetches its pictures. Links between files in the same repository keep working: click one and that file is fetched too.

A few rules keep this safe:

- Only `https` addresses on the public internet are fetched. Addresses on your own computer or local network are refused.
- Files over 5 MB are refused; so are web pages (HTML).
- Downloads are stored in a cache, marked as coming from the internet, and removed once you haven't opened them for 30 days. The cache is also kept under 200 MB: past that, the downloads you opened longest ago go first. **Settings → General → Downloads** clears them at once.
- If you edit a downloaded copy, it is yours: fetching the link again never overwrites it, it isn't removed after 30 days, and Clear asks before deleting it.
- Pictures stored beside the document are fetched with it. Pictures over plain `http` are never loaded.

### From other apps

- **Share menu**: in Safari, Finder, Notes and most apps, choose **Share → Hashtag** to send a link, a Markdown file or selected text.
- **Services**: select text or a link in any app, then **App menu → Services → Open in Hashtag**.
- **Quick Look**: select a Markdown file in Finder and press Space for a rendered preview. (Diagrams, maths and pictures aren't shown in Quick Look.)
- **Drag and drop** a file or folder onto the window.

Text sent from another app is saved as a file in `~/Library/Application Support/Hashtag/Shared`, so it is there next time.

### `hashtag://` links

Other apps, scripts and agents can open things in Hashtag with a link:

| Link | Opens |
| --- | --- |
| `hashtag://open?path=/Users/you/notes/plan.md` | A file or folder on this Mac |
| `hashtag://open?path=/Users/you/notes/plan.md&heading=next-steps` | That file, at a section |
| `hashtag://open?url=https://github.com/owner/repo` | A Markdown file from the web |
| `hashtag://open?text=%23%20Hello` | The given text as a new document |

From a terminal: `open "hashtag://open?path=$PWD/README.md"`.

A `path` link points at a file on this Mac, so it only works here: send someone the file, or a web address, instead.

Because any web page can send such a link, Hashtag **asks before** it downloads anything, opens a folder or saves text that arrived this way. A Markdown or text file on your Mac simply opens if it is in a folder you have allowed, unless it was downloaded from the internet, in which case Hashtag asks first. Anywhere else, the Open panel that asks for the folder is your say-so. Anything else (programs, huge files, devices) is refused.

### From the command line

```sh
open -a Hashtag README.md            # a file
open -a Hashtag ~/notes              # a folder
```

## Sharing and exporting

The **Share** menu in the toolbar, and the **File** and **Edit** menus, offer:

| Action | Shortcut | Result |
| --- | --- | --- |
| Export as PDF… | ⇧⌘E | A paginated PDF of the page |
| Export as HTML… | | One self-contained HTML file |
| Print… | ⌘P | |
| Copy As → Rich Text | ⌥⌘C | Formatted text for Mail, Notes, Pages, Slack… |
| Copy As → Plain Text | | The words only, no Markdown marks |
| Copy As → Markdown | | The document's source |
| Copy Link to This Section | ⌃⌘C | A link that reopens this document at the section you're reading |
| Share File… | | The system share sheet |

**Copy As** uses the text you've selected, in the page or in the editor, or the whole document when nothing is selected. What is copied is the words and their structure: no pictures or styling travel with it (a picture is copied as its description, or as "[Image]"), and text the document hides outright is left out. Hashtag doesn't judge whether styled text can be read, so text an author has disguised, for instance by colouring it like the background, is copied like any other, links to addresses on your own Mac or network are copied as plain words, maths is copied as TeX, and a short note at the bottom of the window confirms the copy. A link to a section is a `hashtag://` link for a file on your Mac, or the web address for a document you opened from the web.

## Markdown that Hashtag understands

Hashtag renders CommonMark and GitHub Flavored Markdown.

| Feature | How to write it |
| --- | --- |
| Tables, strikethrough, autolinks | As on GitHub |
| Task lists | `- [ ] to do` and `- [x] done` |
| Footnotes | `Text[^1]` and, elsewhere, `[^1]: The note.` |
| Alerts | `> [!NOTE]`, `[!TIP]`, `[!IMPORTANT]`, `[!WARNING]`, `[!CAUTION]` |
| Code | Fenced blocks with a language name are coloured (about 190 languages) and have a Copy button |
| Diagrams | A fenced block marked `mermaid` |
| Maths | `$inline$` and `$$display$$` (KaTeX) |
| Front matter | YAML between `---` lines at the top, shown as a card |
| HTML | Ordinary tags such as `<details>`, `<kbd>`, `<img>` work |

Heading links follow GitHub's rules: `## What's new?` is reached with `#whats-new`.

Diagrams, maths and code colouring load only when a document uses them, which keeps everything else fast.

## Privacy and safety

A Markdown file is treated as untrusted. Nothing in a document can run a script, send you to another page, submit a form or open a program.

- **Remote images**: with **Settings → Reading → Load remote images** off, pictures from the web show a placeholder, so opening a document never tells a server you read it. A document you fetch from the web brings its own pictures with it at that moment; opening the saved copy later contacts nobody while the setting is off.
- **Links to other files**: pictures, PDFs, office documents and plain documents (.txt, .csv, .json and the like) open in their usual app. Source code and scripts open as text in your text editor; they are never run. **Links to programs** are never run either: Hashtag offers to show the file in Finder instead.
- **HTML inside a document** is shown without anything that runs or loads another page (scripts, forms, frames), and with simple styling only: colours, sizes, alignment and spacing are kept; anything that could cover the page or fetch a picture through a style is dropped.
- **Only what you allow.** Hashtag runs in the App Store sandbox: it reads the files and folders you open or allow, and nothing else on your Mac (see [Folders Hashtag may read](#folders-hashtag-may-read)).
- **Nothing is sent anywhere.** Hashtag has no account, no analytics and no network use except fetching a link you asked it to open, and remote images when allowed.

## Keyboard shortcuts

### Files and windows

| Shortcut | Action |
| --- | --- |
| ⌘O | Open a file or folder |
| ⌘L | Open Location (a web link) |
| ⌘N | New window |
| ⌘S | Save |
| ⌘D | Add to or remove from Favourites |
| ⇧⌘R | Reveal in Finder |
| ⇧⌘E | Export as PDF |
| ⌘P | Print |
| ⌘, | Settings |
| ⌘? | This guide |

### Viewing

| Shortcut | Action |
| --- | --- |
| ⌘1 / ⌘2 / ⌘3 | Preview / Split / Edit |
| ⌥⌘1 … ⌥⌘5 | Sidebar: Files, Contents, Tags, Link Check, Search |
| ⇧⌘D | Focus Mode |
| ⌥⌘← / ⌥⌘→ | Collapse / expand all sections |
| ⌘+ / ⌘− / ⌘0 | Bigger / smaller / standard text |

### Finding and going

| Shortcut | Action |
| --- | --- |
| ⌘K | Go to file or heading |
| ⌘F | Find in document |
| ⌘G / ⇧⌘G | Next / previous match |
| ⇧⌘F | Search in folder |
| ⌘[ / ⌘] | Back / forward |
| ⌥⌘G | Show Graph |
| Esc | Close find, a preview, the image viewer or Focus Mode |

### Copying

| Shortcut | Action |
| --- | --- |
| ⌥⌘C | Copy as rich text |
| ⌃⌘C | Copy a link to this section |

## Limits worth knowing

- Files over **50 MB** aren't opened.
- In very large folders, Tags, Link Check, the graph and ⌘K cover the first **4,000** Markdown files, and skip any file over 2 MB. Link Check says so when this applies.
- The graph draws the first **600** files.
- Quick Look previews the first 1 MB of a file.

## Accessibility

- The main things are reachable from the keyboard: the sidebar, ⌘K, the graph (arrow keys and Return), the image viewer and section folding. Dragging files around the graph and hovering for a link preview need a pointer; Tab to a link shows the same preview.
- VoiceOver reads the graph as a list of files and how many links each has.
- With **Reduce Motion** on (System Settings → Accessibility → Motion), the page doesn't fade or scroll smoothly, the sidebar doesn't slide, and the graph appears already arranged. Standard system animations (sheets, menus) follow the system.

## Troubleshooting

**"Hashtag" doesn't appear in the Share menu or Quick Look shows plain text.**
Open Hashtag once from the Applications folder, then check **System Settings → General → Login Items & Extensions → Hashtag** and switch on Quick Look and Sharing.

**A link in my document is reported broken, but it works on GitHub.**
Link Check follows GitHub's heading rules. Check the spelling of the `#section` part: punctuation is dropped and spaces become dashes. If it still looks wrong, please report it.

**A web link says it's a web page, not a Markdown file.**
The address returns HTML. On GitHub, open the file itself (the address contains `/blob/`), not a folder listing.

**The page didn't update when the file changed.**
You probably have unsaved edits: look for the banner at the top. Otherwise use **File → Revert to Saved**.

**Pictures from a web document are missing.**
Only pictures stored beside the document are fetched. Check that **Load remote images** is on for pictures hosted elsewhere.

**A picture shows as a dashed box.**
It wasn't loaded; hover over it for the reason. Either **Load remote images** is off (Settings → Reading), or the picture's address starts with `http://`: Hashtag only loads pictures over `https://`. Changing the address to `https://` usually works. For a picture on your Mac, Hashtag may not be allowed to read its folder: see the next answer.

**Pictures next to a file don't show, or a link asks me to allow a folder.**
Hashtag can only read folders you have opened or allowed. Open the whole folder (**File → Open…**), or click **Allow Folder…** in the bar above the document. A link to a file in another folder shows an Open panel at that folder: click **Allow**. Hashtag remembers what you allow.

## Help and feedback

**Help → Feedback on GitHub** opens the project's issue tracker; **Help → Report a Problem…** starts a new report. **Help → Release Notes** lists what changed in each version, and **Help → Hashtag on GitHub** opens the source.

Hashtag is open source under the MIT licence. **About Hashtag** has its licence (**Licence**), the open-source projects it is built on (**Acknowledgements**) and the full licence text of everything bundled (**Third-Party Licences**).

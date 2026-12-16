---
title: Hashtag Guide
tags: [guide, help]
---

# Hashtag Guide

Hashtag is a light, fast Markdown reader and editor for macOS. It is built for reading first. Open a file or a whole folder and Hashtag shows it as a clean page. The page stays up to date while other apps, or an AI agent, write to it, and Hashtag helps you find your way around.

This guide covers everything the app does. The first time you start Hashtag with nothing to open, it shows this guide. Open it again any time from **Help → Hashtag Guide** (⌘?) or **Read the Guide** on the Welcome screen.

To try things out before opening your own files, choose **Help → Sample Folder**. It's a few linked notes, with tags and a diagram, that open for reading only.

> [!TIP]
> Press **⌘K** and type a few letters of any heading in this guide to jump straight to it.

**In this guide**

1. [Quick start](#quick-start)
2. [Opening files and folders](#opening-files-and-folders)
3. [Folders Hashtag may read](#folders-hashtag-may-read)
4. [The window](#the-window)
5. [Reading](#reading)
6. [Finding your way](#finding-your-way)
7. [Organising a folder](#organising-a-folder)
8. [Editing](#editing)
9. [Working beside an AI agent](#working-beside-an-ai-agent)
10. [Opening from anywhere](#opening-from-anywhere)
11. [Sharing and exporting](#sharing-and-exporting)
12. [Markdown that Hashtag understands](#markdown-that-hashtag-understands)
13. [Settings](#settings)
14. [Privacy and safety](#privacy-and-safety)
15. [Keyboard shortcuts](#keyboard-shortcuts)
16. [Accessibility](#accessibility)
17. [Limits worth knowing](#limits-worth-knowing)
18. [Troubleshooting](#troubleshooting)
19. [Help and feedback](#help-and-feedback)

## Quick start

1. **Try the Sample Folder.** Choose **Help → Sample Folder** (or **Try the Sample Folder** on the Welcome screen) for a few linked notes to practise on. They open for reading only, so nothing there can go wrong.
2. **Open a folder of Markdown.** Choose **File → Open…** (⌘O) and pick a folder, such as a project, a notes folder or a docs folder. Its files appear in the sidebar, and its `README.md` or `index.md` opens first.
3. **Jump around.** Press **⌘K** and type a few letters of a file name or heading. Press Return to go there.
4. **Read comfortably.** Press **⌘+** or **⌘−** to change the text size. Open **Settings** (⌘,) to choose a font, a line width and light or dark.
5. **Leave it open.** When the file changes on disk (you save it in another editor, or an agent writes to it), the page updates by itself and keeps your place.
6. **Edit when you need to.** Press **⌘2** for Split (source beside the page) or **⌘3** for Edit. Press **⌘S** to save and **⌘1** to go back to reading.

> [!NOTE]
> Hashtag can only read the files and folders you open or allow. If a picture or a link needs a folder you haven't allowed, Hashtag asks. See [Folders Hashtag may read](#folders-hashtag-may-read).

## Opening files and folders

| To open | Do this |
| --- | --- |
| A file or folder | **File → Open…** (⌘O), or drag it onto the window or the Dock icon |
| A recent file or folder | **File → Open Recent**, or pick one on the Welcome screen |
| A Markdown file on the web | **File → Open Location…** (⌘L) and paste the link |
| A new, empty file | **File → New File…** (⌥⌘N), then name it and choose where to keep it |
| Another window | **File → New Window** (⌘N) |
| Markdown files by double-click | Make Hashtag the default app (below) |

Opening a **folder** gives you the sidebar: every Markdown file in it, its tags, a link check and folder-wide search. If the folder has a `README.md` or `index.md`, that opens first.

Opening a **single file** shows just that file. The sidebar offers to open the folder it lives in.

The **Welcome screen** appears in a window with nothing open. It lists your recent files and folders, and has **Open File…** and **Open Folder…** buttons. You can also drop a file or folder onto it. Below the buttons, **Read the Guide** opens this guide and **Try the Sample Folder** opens a small folder of notes to explore.

Hashtag reopens the windows you had last time, each at the place you stopped reading.

### Making Hashtag the default

**Settings → General → Make Default** sets Hashtag as the app that opens `.md` files when you double-click them in Finder.

## Folders Hashtag may read

Like every app from the App Store, Hashtag can only read files and folders you give it: the ones you open, drag in or pick in an Open panel. It remembers them, so your windows, recent files and favourites come back after a restart.

When it needs a place you haven't given it (a link to a file in another folder, a recent file from before, a `hashtag://` link from another app) it shows an Open panel at that folder.

- Click **Allow** to let it read the folder: its pictures, its links and the files beside it.
- Or select just the file to allow only that.
- **Cancel** leaves things as they were.

If you pick a folder that doesn't contain what was asked for, Hashtag says so and allows nothing. A file that is a link to a file elsewhere (a `CLAUDE.md` pointing at `../AGENTS.md`, say) asks for the folder of the file it points to. Nothing is asked about a file that doesn't exist: Hashtag just says it's missing.

A **single file** opened on its own can't show pictures or follow links next to it until you allow its folder. A bar above the document offers **Allow Folder…**; **Not Now** hides the bar for that window. Opening the folder instead does the same. The same bar appears when a document shows pictures from another folder you haven't allowed, naming that folder.

## The window

- **Sidebar** (left) has five tabs: **Files**, **Contents**, **Tags**, **Link Check** and **Search**. Switch with the buttons at its top or ⌥⌘1 to ⌥⌘5.
- **Toolbar**: Back and Forward, the file's name and folder, the Preview / Split / Edit switch, Find, and the Share menu.
- **Document**: the page itself.

Hide or show the sidebar with the sidebar button at the left of the toolbar.

## Reading

### Preview, Split and Edit

| Mode | Shortcut | What you see |
| --- | --- | --- |
| Preview | ⌘1 | The rendered page |
| Split | ⌘2 | Source on the left, page on the right, scrolling together |
| Edit | ⌘3 | The Markdown source only |

The same three are in the **View** menu and the switch in the toolbar.

### Appearance

**Settings → Reading** (⌘,) sets:

- **Appearance**: System, Light or Dark.
- **Font**: Sans, Serif or Mono, and its size.
- **Line width**: Narrow, Medium, Wide or Full.

From the keyboard: **⌘+** bigger, **⌘−** smaller, **⌘0** back to the standard size. Text size, appearance and line width are also in the **View** menu; the font is only in Settings.

The page follows the Mac's accent colour. With **Increase Contrast** on (System Settings → Accessibility → Display), its borders and lines get stronger.

### Focus Mode

**View → Focus Mode** (⇧⌘D) hides the sidebar and the toolbar. While the pointer rests on a paragraph, the others dim. Press ⇧⌘D again, or Esc, to leave.

### Reading aids

Each of these can be switched off in **Settings → Reading → Reading aids**.

- **Reading time and word count** sit at the top of every document.
- **Progress bar**: a thin line under the toolbar shows how far through you are.
- **Reopen files where you left off**: reopen a file and Hashtag returns to the place you stopped reading.
- **Preview linked files**: rest the pointer on a link to another Markdown file, or reach it with Tab, and a card shows the start of that file, or of the section the link points to, with its maths typeset. Click the card to open it. The card stays while the file you're reading is being rewritten.

### Collapsing sections

Move the pointer over a heading and a small arrow appears beside it. Click it to fold that section away; click again to bring it back.

- **View → Collapse All Sections** (⌥⌘←) folds everything under the title.
- **View → Expand All Sections** (⌥⌘→) opens it all again.

Find, links and the Contents list open a folded section automatically when they need to show you something inside it. Printing and exporting always include everything.

### Pictures

Click a picture to see it larger. Click it again for actual size; click outside it or press Esc to close. With the keyboard: Tab to the picture and press Return. Small pictures such as icons and badges are left alone.

A picture that can't be shown appears as a dashed box with a label saying why. It may be missing, or on the web while **Load remote images** is off. It may use plain `http`, or be in a folder Hashtag isn't allowed to read.

### Code, diagrams and maths

- **Code blocks** are coloured in about 190 languages when the block names its language. Each has a **Copy** button that copies just the code.
- **Mermaid diagrams** (flowcharts, sequence diagrams, Gantt charts, mind maps and more) are drawn from a fenced block marked `mermaid`.
- **Maths** written in TeX between `$…$` or `$$…$$` is typeset with KaTeX.
- **Front matter** (YAML between `---` lines at the top of a file) is shown as a tidy card.

These load only when a document uses them, which keeps everything else fast. Examples are in [Markdown that Hashtag understands](#markdown-that-hashtag-understands).

## Finding your way

### Go to file or heading (⌘K)

**⌘K** is the fastest way around. Type a few letters, in order, of a file name, a title or a heading anywhere in the folder: `qf` finds "Quadratic formula". Before you type, it lists this document's headings and the files you opened recently. Arrow keys choose; Return opens; Esc closes.

### Finding text

- **⌘F** finds in the open document. **⌘G** and **⇧⌘G** step through the matches; Esc closes the find bar.
- **⇧⌘F** searches every Markdown file in the folder and lists the matching lines in the **Search** tab. Click a result to go to that line.

### Contents

The **Contents** tab (⌥⌘2) shows this document's headings as an outline, with the section you're reading highlighted. Click a heading to go to it.

### Links, back and forward

| To | Use |
| --- | --- |
| Follow a link | Click it. Links to other Markdown files open in the same window, at the `#section` if the link names one |
| Go back or forward | **⌘[** and **⌘]**, or the toolbar arrows |
| Open a web link | Click it: it opens in your browser |

Links to other kinds of file are covered in [Privacy and safety](#privacy-and-safety).

## Organising a folder

### Files

The **Files** tab (⌥⌘1) shows the folder's Markdown files as a tree. Folders with no Markdown inside are left out. The tree updates as files are added, renamed or removed.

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

`tags`, `tag` and `keywords` all work, written as a list in brackets, a comma-separated line, or one per line with dashes. A `title` in front matter is shown in Tags and ⌘K in place of the file name.

### Link Check

The **Link Check** tab (⌥⌘4) reads every file in the folder and lists:

- links to files that don't exist,
- pictures that are missing,
- `#section` links that match no heading.

Click a problem to go to the line. The list updates as files change, and **Check Again** runs it afresh. Web links (`https://…`) aren't checked.

### Graph

**Go → Show Graph** (⌥⌘G) draws the folder as a map: each file is a dot, each link between two files a line. The file you're reading is highlighted. The **?** button in the corner lists the controls:

- Click a dot to open that file. Drag one to rearrange: it stays where you drop it.
- Drag the background, or scroll, to pan.
- Pinch, ⌘-scroll, turn a mouse wheel, or press **⌘+** and **⌘−** to zoom. **⌘0**, or the button in the corner, fits everything.
- Arrow keys move between files; Return opens the selected one; Esc lets go of it.

## Editing

Hashtag's editor is deliberately simple: Markdown source with syntax colouring, in **Edit** (⌘3) or **Split** (⌘2). In Split, the page follows the line you're working on.

- **⌘S** saves. The window's title shows "Edited" until you do.
- **File → Revert to Saved** reads the file from disk again. If you have unsaved changes it asks first, since they would be lost.
- The file keeps its original text encoding, and saving through a symlink updates the real file without breaking the link.
- **Settings → Editor** sets the editor's font size.

### Live reload

When a file changes on disk, the page updates by itself and keeps your place.

If the file changes on disk **while you have unsaved edits**, Hashtag doesn't overwrite either version. A banner offers **Keep My Edits** or **Discard My Edits and Reload**.

If the open file is **moved or deleted**, a banner says so. It offers **Save As…** (save your text somewhere new), **Save Again** (put it back where it was) or **Close**. A file saved somewhere new this way is remembered, like one you opened.

## Working beside an AI agent

Hashtag was made for reading what agents and scripts write. A typical set-up:

1. Open the project folder in Hashtag (⌘O).
2. Let the agent work. Each time it writes a Markdown file (a plan, a report, notes), the page updates in place and keeps your place. The sidebar, Tags, Link Check and ⌘K catch up on their own.
3. Use **⌘K** to jump to whatever it just wrote, and **Link Check** to catch links it got wrong.
4. Agents can open a file in Hashtag for you with a `hashtag://` link, at a section if they like (see [hashtag:// links](#hashtag-links)). For example: `open "hashtag://open?path=$PWD/PLAN.md&heading=next-steps"`.

Files such as `CLAUDE.md` or `AGENTS.md` that are links to a shared file elsewhere open normally. If the shared file is in a folder you haven't allowed, Hashtag asks once.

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
- Downloads are stored in a cache and marked as coming from the internet. They're removed once you haven't opened them for 30 days. The cache is also kept under 200 MB: past that, the downloads you opened longest ago go first. **Settings → General → Downloads** clears them at once.
- If you edit a downloaded copy, it is yours: fetching the link again never overwrites it, it isn't removed after 30 days, and Clear asks before deleting it.
- Pictures stored beside the document are fetched with it. Pictures over plain `http` are never loaded.

### From other apps

- **Share menu**: in Safari, Finder, Notes and most apps, choose **Share → Hashtag** to send a link, a Markdown file or selected text.
- **Services**: select text or a link in any app, then **App menu → Services → Open in Hashtag**.
- **Quick Look**: select a Markdown file in Finder and press Space for a rendered preview. (Diagrams, maths and pictures aren't shown in Quick Look.)
- **Drag and drop** a file or folder onto the window.

Text sent from another app is saved as a Markdown file in Hashtag's own storage, so it is there next time. It appears in Open Recent, and **File → Reveal in Finder** shows where it is.

### `hashtag://` links

Other apps, scripts and agents can open things in Hashtag with a link:

| Link | Opens |
| --- | --- |
| `hashtag://open?path=/Users/you/notes/plan.md` | A file or folder on this Mac |
| `hashtag://open?path=~/notes/plan.md&heading=next-steps` | That file, at a section |
| `hashtag://open?url=https://github.com/owner/repo` | A Markdown file from the web |
| `hashtag://open?text=%23%20Hello&title=Hello` | The given text as a new document |
| `hashtag:///Users/you/notes/plan.md#next-steps` | Short form of a path, with a section |
| `hashtag://https://github.com/owner/repo` | Short form of a web link |

From a terminal: `open "hashtag://open?path=$PWD/README.md"`.

A `path` link points at a file on this Mac, so it only works here: send someone the file, or a web address, instead.

Because any web page can send such a link, Hashtag **asks before** it downloads anything, opens a folder or saves text that arrived this way.

- A Markdown or text file on your Mac simply opens if it is in a folder you have allowed. If it was downloaded from the internet, Hashtag asks first.
- For a file anywhere else, Hashtag first asks whether to open it, then shows the Open panel for its folder.
- In these questions Return alone does nothing, so a link that arrives while you're typing can't be accepted by accident. Click **Open** or press **⌘Return**.
- Anything else (programs, huge files, devices) is refused.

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
| Export as HTML… | | One self-contained HTML file, with the document's pictures inside it (up to about 40 MB of them; past that, they're linked) |
| Print… | ⌘P | |
| Copy As → Rich Text | ⌥⌘C | Formatted text for Mail, Notes, Pages, Slack… |
| Copy As → Plain Text | | The words only, no Markdown marks |
| Copy As → Markdown | | The Markdown source |
| Copy Link to This Section | ⌃⌘C | A link that reopens this document at the section you're reading |
| Share File… | | The system share sheet |

**Copy As** uses the text you've selected, in the page or in the editor, or the whole document when nothing is selected. A short note at the bottom of the window confirms the copy.

- **Markdown** from a selection in the page is the source of the paragraphs, list items and other blocks the selection touches. A few words selected inside one paragraph are copied just as they are.

- What is copied is the words and their structure. No pictures or styling travel with it: a picture is copied as its description, or as "[Image]". Maths is copied as TeX.
- Text the document hides outright is left out. Hashtag doesn't judge whether styled text can be read, so text an author has disguised (coloured like the background, for instance) is copied like any other.
- Links to addresses on your own Mac or network are copied as plain words.

A link to a section is a `hashtag://` link for a file on your Mac, or the web address for a document you opened from the web.

## Markdown that Hashtag understands

Hashtag renders CommonMark and GitHub Flavored Markdown.

| Feature | How to write it |
| --- | --- |
| Headings | `# Title`, `## Section`, down to `######` |
| Emphasis | `*italic*`, `**bold**`, `~~struck~~`, `` `code` `` |
| Links and pictures | `[text](other.md#section)`, `![description](images/pic.png)` |
| Tables, autolinks | As on GitHub |
| Task lists | `- [ ] to do` and `- [x] done` |
| Footnotes | `Text[^1]` and, elsewhere, `[^1]: The note.` |
| Alerts | `> [!NOTE]`, `[!TIP]`, `[!IMPORTANT]`, `[!WARNING]`, `[!CAUTION]` |
| Code | Fenced blocks with a language name are coloured and have a Copy button |
| Diagrams | A fenced block marked `mermaid` |
| Maths | `$inline$` and `$$display$$` (KaTeX) |
| Front matter | YAML between `---` lines at the top, shown as a card |
| HTML | Ordinary tags such as `<details>`, `<kbd>`, `<img>` work |

Heading links follow GitHub's rules: `## What's new?` is reached with `#whats-new`.

**An alert**

```markdown
> [!WARNING]
> Back up before you migrate.
```

> [!WARNING]
> Back up before you migrate.

**A diagram**

````markdown
```mermaid
flowchart LR
  Draft --> Review --> Publish
```
````

```mermaid
flowchart LR
  Draft --> Review --> Publish
```

**Maths**

```markdown
The roots are $x = \frac{-b \pm \sqrt{b^2 - 4ac}}{2a}$.
```

The roots are $x = \frac{-b \pm \sqrt{b^2 - 4ac}}{2a}$.

## Settings

Open with **Hashtag → Settings…** (⌘,).

**General**

| Setting | What it does |
| --- | --- |
| Default app | **Make Default** opens `.md` files in Hashtag from Finder |
| Recent files | **Clear** empties File → Open Recent |
| Downloads | How much space documents opened from the web use, and **Clear** (it asks before deleting any you've edited) |

**Reading**

| Setting | What it does |
| --- | --- |
| Appearance | System, Light or Dark |
| Font, Size | Sans, Serif or Mono, and the text size |
| Line width | Narrow, Medium, Wide or Full |
| Reading time and word count | Shown at the top of each document |
| Progress bar | A thin line under the toolbar |
| Preview linked files | The card that appears over links to Markdown files |
| Reopen files where you left off | Returns to your place in each file |
| Load remote images | When off, pictures from the web show a placeholder and the page contacts no server |

**Editor**

| Setting | What it does |
| --- | --- |
| Font size | The size of the text in Edit and Split |

## Privacy and safety

A Markdown file is treated as untrusted. Nothing in a document can run a script, send you to another page, submit a form or open a program.

- **Remote images**: with **Settings → Reading → Load remote images** off, pictures from the web show a placeholder, so opening a document never tells a server you read it. A document you fetch from the web brings its own pictures with it at that moment. Opening the saved copy later contacts nobody while the setting is off.
- **Links to other files**:
  - Pictures, PDFs, office documents and plain documents (.txt, .csv, .json and the like) open in their usual app.
  - Source code and scripts open as text in your text editor; they are never run.
  - **Links to programs** are never run either: Hashtag offers to show the file in Finder instead.
- **HTML inside a document** is shown without anything that runs or loads another page (scripts, forms, frames). Only simple styling is kept: colours, sizes, alignment and spacing. Anything that could cover the page or fetch a picture through a style is dropped.
- **Only what you allow.** Hashtag runs in the App Store sandbox: it reads the files and folders you open or allow, and nothing else on your Mac (see [Folders Hashtag may read](#folders-hashtag-may-read)).
- **Nothing is sent anywhere.** Hashtag has no account and no analytics. It uses the network only to fetch a link you asked it to open, and for remote images when you allow them.

## Keyboard shortcuts

### Files and windows

| Shortcut | Action |
| --- | --- |
| ⌘O | Open a file or folder |
| ⌘L | Open Location (a web link) |
| ⌥⌘N | New file |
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
| ⌘+ / ⌘− / ⌘0 | Bigger / smaller / standard text (in the graph: zoom in, out, fit) |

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

## Accessibility

- The main things are reachable from the keyboard: the sidebar, ⌘K, the graph (arrow keys and Return), the image viewer, link previews (Tab to a link) and section folding. Dragging files around the graph needs a pointer.
- VoiceOver reads the graph as a list of files and how many links each has, and announces ⌘K results as you move through them.
- With **Reduce Motion** on (System Settings → Accessibility → Motion), the page doesn't fade or scroll smoothly, the sidebar doesn't slide, and the graph appears already arranged. Standard system animations (sheets, menus) follow the system.
- With **Increase Contrast** on, the page's borders and lines get stronger.

## Limits worth knowing

- Files over **50 MB** aren't opened.
- In very large folders, Tags, Link Check, the graph and ⌘K cover the first **4,000** Markdown files, and skip any file over 2 MB. Link Check says so when this applies.
- The graph draws the first **600** files.
- Quick Look previews the first 1 MB of a file.
- Web documents over 5 MB aren't downloaded, and the download cache is kept under 200 MB.

## Troubleshooting

**"Hashtag" doesn't appear in the Share menu, or Quick Look shows plain text.**
Open Hashtag once from the Applications folder. Then check **System Settings → General → Login Items & Extensions → Hashtag** and switch on Quick Look and Sharing.

**A link in my document is reported broken, but it works on GitHub.**
Link Check follows GitHub's heading rules. Check the spelling of the `#section` part: punctuation is dropped and spaces become dashes. If it still looks wrong, please report it.

**A web link says it's a web page, not a Markdown file.**
The address returns HTML. On GitHub, open the file itself (the address contains `/blob/`), not a folder listing.

**The page didn't update when the file changed.**
You probably have unsaved edits: look for the banner at the top. Otherwise use **File → Revert to Saved**.

**Pictures from a web document are missing.**
Only pictures stored beside the document are fetched. Check that **Load remote images** is on for pictures hosted elsewhere.

**A picture shows as a dashed box.**
It wasn't loaded, and the label says why.
- **Load remote images** may be off (Settings → Reading).
- The picture's address may start with `http://`. Hashtag only loads pictures over `https://`, and changing the address to `https://` usually works.
- For a picture on your Mac, Hashtag may not be allowed to read its folder: see the next answer.

**Pictures next to a file don't show, or a link asks me to allow a folder.**
Hashtag can only read folders you have opened or allowed. Open the whole folder (**File → Open…**), or click **Allow Folder…** in the bar above the document. A link to a file in another folder shows an Open panel at that folder: click **Allow**. The link's preview card says this too, instead of showing the file. Hashtag remembers what you allow.

**Sharing a file to Hashtag from Finder asks to allow its folder.**
The Share menu passes Hashtag the file's location but not permission to read it. Allow the folder once and it won't ask again. Or open the file with a double-click or **File → Open…** instead.

## Help and feedback

- **Help → Hashtag Guide** (⌘?) opens this guide.
- **Help → Sample Folder** opens a few example notes to try the sidebar, tags, links and graph on.
- **Help → What’s New in Hashtag** shows what changed in this version. It also opens by itself the first time you start Hashtag after an update; **Release Notes** in it opens the full notes at that version.
- **Help → Release Notes** lists what changed in each version.
- **Help → Feedback on GitHub** opens the project's discussions, for ideas and questions.
- **Help → Report a Problem…** starts a bug report on GitHub.
- **Help → Hashtag on GitHub** opens the source.

Hashtag is open source under the MIT licence. **About Hashtag** has:
- its licence (**Licence**);
- the open-source projects it is built on (**Acknowledgements**);
- the full licence text of everything bundled (**Third-Party Licences**).

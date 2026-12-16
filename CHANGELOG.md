# Release notes

## 1.1.0

### New
- **File → New File…** (⌥⌘N) starts an empty Markdown file where you choose, ready to write in.
- Folder search shows matches as it finds them, and lists a file whose name matches even if it can’t be read.

### Fixed
- With **Load remote images** off, following a link to a saved web document no longer contacts its site.
- When a file was saved on two devices and iCloud chose one version, the other is kept in **File → Open Recent**.
- A document too large for its page no longer reloads for ever.

## 1.0.0

The first version.

### Getting started
- The Hashtag Guide opens by itself on first launch, and from **Help → Hashtag Guide** (⌘?) or the Welcome screen after that.
- A Sample Folder of linked notes to explore, from the Welcome screen or **Help → Sample Folder**.
- After an update, a What’s New window lists what changed, once. Open it again from **Help → What’s New in Hashtag**.

### Reading
- CommonMark and GitHub Flavored Markdown, with footnotes, alerts and front matter shown as a card.
- Coloured code blocks with a Copy button, Mermaid diagrams, KaTeX maths.
- Reading time and word count, a progress bar, collapsible sections, hover previews of linked files, an image viewer.
- A picture that isn't loaded shows a labelled placeholder that says why.
- Hashtag reopens the windows you had last time, each where you stopped reading.
- Light and dark appearance, three fonts, text size, line width, Focus Mode.
- Live reload when a file changes on disk; a banner instead of an overwrite if you have unsaved edits.

### Finding your way
- ⌘K: jump to any file or heading in the folder.
- Find in the document and search across the folder.
- Contents outline, back and forward, links between Markdown files.

### Organising
- Sidebar with Files, Contents, Tags, Link Check and Search.
- Favourites and recent files per folder.
- Link Check lists dead links, missing images and `#section` links that match no heading.
- A graph of how the files in a folder link together, with scroll, pinch and keyboard zoom.

### Opening from anywhere
- Open Location (⌘L) for GitHub, GitLab, gists and any Markdown link. A GitHub repository opens its README, and links between its files keep working.
- Share menu extension, a Services item, and Quick Look previews in Finder.
- `hashtag://` links for scripts and agents, optionally at a section.
- Make Default in Settings opens `.md` files from Finder.

### Editing and sharing
- Edit and Split views with Markdown colouring; saves keep the file's encoding and symlinks.
- Export to PDF and HTML, print.
- Copy As: rich text, plain text, Markdown, or a link to the section you're reading, from the page or the editor.
- A downloaded document you've edited is never overwritten or cleared without asking.
- If the open file is moved or deleted, a banner offers Save As, Save Again or Close.

### Safety
- Documents can't run script, navigate or launch programs.
- Web fetches are https-only, public hosts only, size-capped and quarantined; links from outside ask first.
- Runs in the App Store sandbox: it reads only the files and folders you give it, remembers them between launches, and asks with an Open panel for anywhere else.
- An option to stop remote images loading, enforced by WebKit itself; pictures over plain `http` never load.
- HTML inside a document keeps simple styling only, and can't cover the page or fetch pictures through styles.
- Links to text files open in your text editor; links to programs are only ever shown in Finder.
- Copy As carries words and structure only: no pictures, no text the document hides outright, no addresses on your own Mac or network.
- The guide, release notes and licences that come with the app open for reading only.

### Accessibility
- Keyboard access throughout, including the graph and image viewer; VoiceOver labels; Reduce Motion and Increase Contrast are respected; the page follows the Mac's accent colour.

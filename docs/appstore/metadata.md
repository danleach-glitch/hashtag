# App Store listing

What App Store Connect shows for Hashtag. `scripts/store-screenshots.sh` makes the screenshots; this file is the text. Limits are Apple's. App Store Connect refuses the ⌘ character in this text: write Command-K.

## Name (30)

Hashtag: Markdown Editor

("Hashtag" alone is taken on the App Store; the app itself is still called Hashtag.)

## Subtitle (30)

A light, fast Markdown reader

## Promotional text (170)

Open a Markdown file or a whole folder and read it beautifully. Diagrams, code, maths, instant search and live reload, in a native Mac app of about 12 MB.

## Keywords (100)

md,viewer,notes,readme,mermaid,katex,preview,quick look,github,docs,writing,wiki,math,code,diagram

## Description (4000)

Hashtag is a light, fast Markdown reader and editor, made for the Mac.

Open a file or a whole folder and get a clean, beautifully set page in an instant. It stays up to date while you, another app or an AI agent writes to the file. Hashtag is about 12 MB and opens straight away, with no account, no sign-in and no tracking.

READS EVERYTHING
• CommonMark and GitHub Flavored Markdown: tables, task lists, footnotes, alerts and front matter shown as a card
• Code coloured in about 190 languages, with a Copy button
• Mermaid diagrams and KaTeX maths, loaded only when a page uses them, so everything else stays quick
• Reading time, a progress bar, collapsible sections, link previews on hover and an image viewer
• Light and dark appearance, three fonts, adjustable text size and line width, and Focus Mode

FIND ANYTHING IN A KEYSTROKE
• Command-K jumps to any file or heading in the folder with a few letters
• Find in the page, or search the whole folder
• A contents outline, back and forward, and links between your Markdown files that just work

MADE FOR FOLDERS OF NOTES
• A file tree with favourites and recent files
• Tags from front matter
• Link Check finds dead links, missing images and #section links that go nowhere
• A graph of how your files link together

READ AND WRITE
• Preview, Split and Edit views, with Markdown colouring in the editor
• Saves keep your file's encoding, and a banner warns you instead of overwriting unsaved edits
• Export to PDF or HTML, or print
• Copy as rich text, plain text, Markdown, or a link to the section you're reading

OPENS FROM ANYWHERE
• Open a GitHub, GitLab or gist link with Command-L; a repository opens its README, and links between its files keep working
• The Share menu and Services from other apps
• Quick Look previews in Finder: press Space on any .md file
• hashtag:// links for scripts and agents, optionally at a section
• Make it the default app for .md files in one click

PRIVATE AND SAFE BY DESIGN
• No account, no analytics, nothing collected
• Runs in the App Store sandbox and reads only the files and folders you give it
• Documents can't run scripts or open programs
• An option to block remote images, enforced by WebKit itself

Built with SwiftUI and AppKit for macOS 26. Full keyboard control, VoiceOver labels, and support for Reduce Motion and Increase Contrast.

Hashtag is open source under the MIT licence: github.com/danleach-glitch/hashtag

## What's New (version 1.0.0)

The first version of Hashtag.

## URLs

- Support: https://github.com/danleach-glitch/hashtag/issues
- Marketing: https://github.com/danleach-glitch/hashtag
- Privacy policy: https://github.com/danleach-glitch/hashtag/blob/main/PRIVACY.md

## Other settings

- Apple ID: 6842309933, SKU hashtag-mac, primary language English (U.K.)
- Price: free, all countries

- Category: Productivity (secondary: Developer Tools)
- Age rating: 4+ (none of the content questions apply)
- App Privacy: Data Not Collected
- Copyright: 2026 Dan Leach
- Export compliance: uses only the encryption built into macOS (https), so it's exempt (`ITSAppUsesNonExemptEncryption` = NO)

## App Review notes

App Review asked for these (Guideline 2.1, December 2026), with a screen recording on a real Mac that starts with launching the app. Keep them in App Review Information → Notes.

```
1. Video: "how-to-review-hashtag.mp4" is attached (2 minutes, no sound, captions on screen). It is recorded in the real app on a real Mac, starting with launching it, and shows each step below, what the app doesn't do, and five things to test. The app has no accounts, no user-generated content shared with other users, and no paid content or in-app purchases.

Five things to test:
- Help > Sample Folder: read the built-in notes.
- Command-K, type "road", press Return: jump to a note.
- Option-Command-3 for Tags, then Option-Command-G for the graph.
- Command-O to open your own Markdown file, Command-2 to edit beside the page, Command-S to save.
- Command-L, then https://github.com/danleach-glitch/hashtag: read a public document.

2. Purpose and audience: Hashtag is a native Mac reader and editor for Markdown files, the plain-text format used for READMEs, documentation, notes and AI-generated text. It is for writers, developers, students and anyone who keeps notes or documents in Markdown. It shows a Markdown file, or a whole folder of them, as a clean, readable page with diagrams, maths and highlighted code, updates live while the file changes, makes a folder searchable and navigable in a keystroke, and lets the user edit and export. It is free, needs no account and collects no data.

3. Setup and access: no login, account or setup is needed. Choose Help > Sample Folder (also on the Welcome screen) for a built-in folder of linked notes. Click files in the sidebar to read them; press Command-K to jump to any file or heading. Open your own folder with File > Open, and use the toolbar's Preview / Split / Edit control to edit (the Sample Folder is read only). The Tags, Link Check and Search tabs are at the top of the sidebar; Go > Show Graph shows how notes link. File > Open Location (Command-L) opens a public Markdown link, e.g. https://github.com/danleach-glitch/hashtag. Press Space on a .md file in Finder for a Quick Look preview.

4. External services: none are needed for the core functionality. There is no server, account service, analytics, advertising, payment processor or AI service; the app works fully offline on local files. The network is used only when the user asks: opening a web link downloads that one document over https straight from the site named (e.g. github.com, raw.githubusercontent.com), and pictures inside a document load from wherever the document points, as in a browser (Settings > Reading > Load remote images turns that off).

5. Regional differences: none. The app works the same in every region where it is offered.

6. Regulated industry / third-party material: not applicable. The open-source components it bundles (markdown-it, highlight.js, KaTeX, Mermaid) are used under their licences, listed in the app under Hashtag > About Hashtag > Acknowledgements.
```

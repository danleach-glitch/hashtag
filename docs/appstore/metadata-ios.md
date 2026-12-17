# App Store listing: iPhone

Version 1.0.0 was submitted for review on 17 December 2026. The iPhone app joins the Mac app's record (Apple ID 6842309933, bundle id `com.danleach.hashtag`) as a second platform: one free app on both. Anything not here is as in [metadata.md](metadata.md): category, price, age rating, App Privacy, URLs, copyright, export compliance.

## Shared with the Mac listing

The name and subtitle are the same on every platform, and stay as they are: "Hashtag: Markdown Editor", "A light, fast Markdown reader".

## Promotional text (170)

Open a Markdown file, a whole folder or a GitHub link and read or edit it on your iPhone: diagrams, code, maths and search. Free, with no account.

## Keywords (100)

md,viewer,notes,readme,mermaid,katex,preview,quick look,github,docs,writing,wiki,math,code,diagram

## Description (4000)

Hashtag is a light, fast Markdown reader and editor for iPhone. It opens .md files as the clean, well-set pages they were meant to be.

READS EVERYTHING
• CommonMark and GitHub Flavored Markdown: tables, task lists, footnotes, alerts and front matter shown as a card
• Code coloured in about 190 languages, with a Copy button
• Mermaid diagrams and KaTeX maths
• Collapsible sections, reading time, a progress bar and a picture viewer
• Light and dark appearance, three fonts and adjustable text size

OPENS FROM ANYWHERE
• A file or a whole folder, from iCloud Drive, your iPhone or any app in Files
• A GitHub repository or file, a gist, or any Markdown file on the web, kept to read offline
• Files sent from other apps with the Share button
• Quick previews of Markdown attachments in other apps
• Can be set in the Files app to open your .md files every time

EDIT WHEN YOU NEED TO
• See the Markdown itself, coloured as you type
• Buttons above the keyboard for headings, bold, italic, lists, tasks and links
• Saves by itself, into the same file, wherever it is kept
• If the file changed somewhere else meanwhile, asks which version to keep instead of writing over it; a version iCloud sets aside is kept too
• Start a new file and keep it wherever you like

FIND YOUR WAY
• Search the names and text of every Markdown file in a folder
• Find in the page
• A contents list that jumps to any heading
• Links between your Markdown files work
• Reopens each document where you stopped reading

PRIVATE AND SAFE BY DESIGN
• No account, no analytics, nothing collected
• Reads only the files and folders you give it
• Documents can't run scripts
• An option to block remote images, enforced by WebKit itself

Hashtag is open source under the MIT licence: github.com/danleach-glitch/hashtag

## What's New (version 1.0.0)

The first version of Hashtag for iPhone.

## Screenshots

At least one is required, up to ten: 1260 × 2736 (what an iPhone Air takes), 1290 × 2796 or 1320 × 2868, portrait. In this order:

1. A document with headings and code
2. A Mermaid diagram
3. A folder being searched
4. The contents list
5. Editing, with the keyboard up
6. Maths, in dark appearance

Use documents that don't describe the Mac app (the Sample Folder does) and show nobody's real files.

## App Review notes

Attach the video `how-to-review-hashtag-iphone.mp4` (filmed on a real iPhone, starting with launching the app; Apple asked for a recording for the Mac app). App Store Connect takes one attachment.

```
1. Video: "how-to-review-hashtag-iphone.mp4" is attached (1 min 42 s, recorded on a real iPhone, starting with launching the app). It shows the main features, what the app doesn't do and five things to test:
- Tap Guide on the home screen: a document that comes with the app.
- Tap + > Open Web Address and enter github.com/danleach-glitch/hashtag.
- Tap + > New File, name it, choose where to keep it and write: it saves by itself.
- Tap + > Open Folder, choose a folder with Markdown files in it, search it and open a result.
- In a document, tap the text button at the bottom right: try Dark, then Load remote images.
The app has no accounts, no user-generated content shared with other users, and no paid content or in-app purchases.

2. Purpose and audience: Hashtag is a reader and editor for Markdown files, the plain-text format used for READMEs, documentation, notes and AI-generated text. It is for developers, writers, students and anyone who keeps documents in Markdown. It is free, needs no account and collects no data.

3. Setup and access: no login or setup is needed, and the first three tests above need no files of your own. To edit a file, open it and tap the pencil at the top (the guide and web pages are for reading only). In a document, the buttons at the bottom show the contents, find words, and change the text and appearance; the ... menu shares, copies and folds sections.

4. External services: none. There is no server, account service, analytics, advertising, payment processor or AI service. The network is used only to download a document the user asked for, over https from the site named, and for pictures inside a document, which load from wherever it points (Settings > Load remote images turns that off).

5. Regional differences: none.

6. Regulated industry / third-party material: not applicable. The open-source components it bundles (markdown-it, highlight.js, KaTeX, Mermaid) are used under their licences, listed under Settings > Acknowledgements.
```

## Before submitting

- The change is on `main`: the privacy policy link in the app and in App Store Connect opens `PRIVACY.md` there.
- Checked on a real iPhone: the claims above about iCloud Drive, saving there, sharing from other apps and previews of attachments.
- The build has been installed from TestFlight and used.

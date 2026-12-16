# Privacy policy

*Last updated 16 December 2026. It covers Hashtag for Mac and for iPhone.*

Hashtag collects nothing. It has no account, no analytics, no crash reporting of its own and no advertising, and it doesn't send anything about you or your documents anywhere.

## What stays on your device

- The files and folders you open are read where they are. Hashtag keeps a bookmark to each so it can open them again after a restart, plus your settings, recent files, favourites and reading positions. All of this stays on your Mac or iPhone, in the app's own container, and in your own backups of it.
- Markdown you open from a web link, and text shared from other apps, is kept in the app's own storage on your device. On iPhone, **Settings → Clear Downloads** deletes what was downloaded.
- On iPhone, edits that couldn't be saved to their file yet are kept in the app's own storage until you decide what to do with them.

## When Hashtag uses the network

- **When you ask it to open a link** (Open Location or the Share menu on a Mac, Open Web Address on iPhone, or a `hashtag://` link you accept), it downloads that one document over https from the site you named. On iPhone, opening a downloaded document again after iOS or you have cleared it, or choosing Get Latest Version, downloads it again.
- **A newer copy of something you downloaded** is fetched from the same site when you open it and your copy is over a day old (on a Mac, when you follow a link to it), along with any pictures it is missing. This doesn’t happen with **Load remote images** turned off.
- **Pictures in a document** load from wherever the document points, as they would in a browser, so those sites see an ordinary request from your device. Turn off **Load remote images** in Settings to stop this; WebKit then refuses every web request a page makes.

Those requests go straight from your device to the site concerned. Hashtag's developer never sees them.

## Apple

If you've agreed to share analytics with developers in macOS or iOS, Apple may pass on anonymous crash reports and usage statistics under [Apple's privacy policy](https://www.apple.com/legal/privacy/). That is Apple's service and your choice, under Privacy & Security → Analytics & Improvements in your device's settings.

## Contact

Questions about privacy: open an issue at <https://github.com/danleach-glitch/hashtag/issues>, or for anything private see [SECURITY.md](SECURITY.md).

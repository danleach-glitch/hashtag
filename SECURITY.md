# Security

Hashtag treats every Markdown file, web page and `hashtag://` link as untrusted. If you find a way around that, please tell us privately first.

## Reporting a problem

Use [Report a vulnerability](https://github.com/danleach-glitch/hashtag/security/advisories/new) on GitHub. Only the maintainer sees it. Please include the Hashtag and macOS versions and, if you can, a file or link that shows the problem.

You'll get a reply within a week. Once a fix is in an App Store release, the advisory is published with credit to you, unless you'd rather not be named.

## What counts

For example:

- a document that runs script, navigates the page, opens another app or reads files it shouldn't
- a document that loads anything from the web while "Load remote images" is off
- a `hashtag://` link that opens, fetches or saves something without asking when it should ask
- a web fetch that reaches a private or local address, or writes outside the cache
- a way out of the App Store sandbox, or the Share extension's hand-off being spoofed

Only the latest version is supported.

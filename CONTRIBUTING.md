# Contributing to Hashtag

Thanks for helping. Hashtag is a small project, so the most useful things are often the simplest: a clear bug report, a document that renders wrongly, or a note on what you wish it did.

## Ways to help

- **Report a problem**: [open an issue](https://github.com/danleach-glitch/hashtag/issues/new/choose). In the app it's Help → Report a Problem.
- **Suggest something**: talk an idea through in [Discussions → Ideas](https://github.com/danleach-glitch/hashtag/discussions/categories/ideas), or file a feature request if you know what you want.
- **Ask a question**: [Discussions → Q&A](https://github.com/danleach-glitch/hashtag/discussions/categories/q-a). Check the [guide](docs/Guide.md) first; it covers every feature.
- **Fix something**: issues labelled [good first issue](https://github.com/danleach-glitch/hashtag/labels/good%20first%20issue) are a place to start. For anything bigger than a small fix, open an issue first so we can agree on the approach before you spend time on it.
- **Security problems** go through [SECURITY.md](SECURITY.md), not public issues.

## What fits

Hashtag is a Markdown *reader* first, with an editor beside it. It aims to stay light, fast, native and private: no accounts, no analytics, nothing loaded until a document needs it. Changes that add weight to every launch, or that reach the network without being asked, are unlikely to be taken. Changes that make reading nicer, faster or more accessible very likely will be.

## Building

See [Build](README.md#build) in the README: Xcode 26, Node 22+ and XcodeGen. In short:

```sh
brew install xcodegen
(cd web && npm ci && npm run build)
xcodegen generate
open Hashtag.xcodeproj
```

[CLAUDE.md](CLAUDE.md) is a tour of how the code is laid out, written for AI coding agents but just as useful for people: where things live, the sandbox rules, and how to snapshot the UI from the command line.

## Pull requests

- Keep each one to one change, and say why in the description.
- Run the tests: `(cd web && npm test)` and `xcodebuild -project Hashtag.xcodeproj -scheme Hashtag test`. Add tests for new behaviour, especially anything in `web/src/reader.js` or the code that handles links and files from outside.
- If you change `web/src`, run `npm run build` and commit the output in `Hashtag/Resources/web`.
- Run `xcodegen generate` after adding or removing Swift files (the project file is generated).
- Update `docs/Guide.md` and `CHANGELOG.md` when behaviour changes.
- Security rules matter more than convenience: anything from a document, a web page or a `hashtag://` link is hostile until checked. See "Links from outside" and "Sandbox" in CLAUDE.md.

By contributing you agree your work is released under the [MIT licence](LICENSE), and to follow the [code of conduct](CODE_OF_CONDUCT.md).

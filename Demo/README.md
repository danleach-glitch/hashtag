---
title: Welcome to Hashtag
description: A quiet, fast Markdown reader for macOS.
tags: [markdown, macos, demo]
author: Dan
date: 2026-12-02
status: Draft
---

# Welcome to Hashtag

Hashtag renders **CommonMark** and **GitHub Flavored Markdown** — tables, task lists, ~~strikethrough~~, footnotes[^1] and more. Links to other files open right here: try [Diagrams](guides/diagrams.md) or [Math](guides/math.md).

> [!TIP]
> Open a whole folder with **⌘O** and every Markdown file shows up in the sidebar. Press **⇧⌘F** to search across all of them.

<img src="images/hashtag-icon.png" alt="The Hashtag app icon (click to zoom)" width="120">

## What's inside

- [x] Clean, fast rendering
- [x] Syntax highlighting with a copy button
- [x] Table of contents in the sidebar
- [x] Live reload when the file changes on disk
- [ ] Your next idea

## A table

| Feature        | Shortcut | Notes                         |
| -------------- | :------: | ----------------------------- |
| Preview        |   ⌘1     | Default reading view          |
| Split          |   ⌘2     | Editor and preview side by side |
| Edit           |   ⌘3     | Just the text                 |
| Find           |   ⌘F     | Highlights every match        |
| Focus mode     |   ⇧⌘D    | Hides everything but the text |

## Code

```swift
struct Greeting: View {
    let name: String
    var body: some View {
        Text("Hello, \(name)!")
            .font(.title)
    }
}
```

```python
def fibonacci(n: int) -> list[int]:
    a, b, out = 0, 1, []
    for _ in range(n):
        out.append(a)
        a, b = b, a + b
    return out
```

```bash
# Watch an agent write this file and see it update live
echo "- [x] Live reload works" >> README.md
```

## Quotes and more

> Simplicity is prerequisite for reliability.
> — Edsger W. Dijkstra

Inline `code`, <kbd>⌘</kbd> <kbd>K</kbd>, and a [link to the web](https://commonmark.org).

---

[^1]: Footnotes collect at the bottom of the page, like this one.

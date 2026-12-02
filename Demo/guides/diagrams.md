---
title: Diagrams
tags: [mermaid, demo]
---

# Diagrams

Hashtag draws **Mermaid** diagrams from fenced code blocks. Back to the [welcome page](../README.md), or see [the maths guide](math.md#math).

## Flowchart

```mermaid
flowchart LR
    A[Agent writes file] --> B{Changed on disk?}
    B -- yes --> C[Hashtag reloads]
    B -- no --> D[Keep reading]
    C --> D
```

## Sequence

```mermaid
sequenceDiagram
    participant You
    participant Hashtag
    participant Disk
    You->>Hashtag: Open folder
    Hashtag->>Disk: Watch for changes
    Disk-->>Hashtag: README.md updated
    Hashtag-->>You: Re-render, keep scroll position
```

## Pie

```mermaid
pie title Where the time goes
    "Reading" : 60
    "Editing" : 25
    "Searching" : 15
```

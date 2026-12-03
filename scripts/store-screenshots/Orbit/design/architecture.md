# Architecture

Every device keeps a full copy; the relay only passes changes on. See the [Sync API](../reference/sync-api.md).

## How a change travels

```mermaid
sequenceDiagram
    participant A as Laptop
    participant S as Relay
    participant B as Phone
    A->>S: push(changes since v41)
    S-->>A: ack v42
    S->>B: notify(v42)
    B->>S: pull(since v40)
    S-->>B: changes v41…v42
    Note over B: merge, then render
```

## Components

```mermaid
flowchart LR
    UI[Editor] --> Q[Offline queue]
    Q --> E[Sync engine]
    E <--> R[(Relay)]
    E --> D[(Local store)]
```

## Rules

1. A change is never lost: it stays queued until the relay acknowledges it.
2. Merges are deterministic, so every device ends in the same state ([proof](../research/conflicts.md)).
3. The relay never reads note contents.

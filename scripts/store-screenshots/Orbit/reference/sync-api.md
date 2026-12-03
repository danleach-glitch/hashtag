---
title: Sync API
tags: [reference, api]
---

# Sync API

Two calls do almost everything. Both are idempotent, so a retry is always safe.

## Push

```swift
struct Change: Codable, Sendable {
    let id: UUID
    let version: Int
    let ops: [Operation]
}

func push(_ changes: [Change]) async throws -> Int {
    let reply = try await relay.post("/v1/push", body: changes)
    return reply.version          // the new head
}
```

## Pull

```typescript
export async function pull(since: number): Promise<Change[]> {
  const res = await fetch(`/v1/pull?since=${since}`);
  if (!res.ok) throw new Error(`pull failed: ${res.status}`);
  return (await res.json()).changes;
}
```

## Errors

| Code | Meaning | What to do |
| --- | --- | --- |
| `409` | Stale version | Pull, merge, push again |
| `413` | Batch too large | Split into smaller batches |
| `429` | Too many requests | Back off and retry |

> [!WARNING]
> Never retry a `413` unchanged: it will fail the same way.

---
title: Conflict maths
tags: [research, sync]
---

# Conflict maths

Why two devices that see the same changes, in any order, end up identical. Background in [Architecture](../design/architecture.md).

## Merge is a join

For states $a$, $b$ and $c$, the merge $\sqcup$ is commutative, associative and idempotent:

$$
a \sqcup b = b \sqcup a, \qquad (a \sqcup b) \sqcup c = a \sqcup (b \sqcup c), \qquad a \sqcup a = a
$$

So the final state depends only on the *set* of changes received, not their order.

## How often do edits collide?

With $n$ devices each editing a note at rate $\lambda$ per hour, the chance of at least one overlap in a window $t$ is

$$
P(\text{conflict}) = 1 - e^{-\lambda^2 n(n-1)\,t^2/2}
$$

For two devices at $\lambda = 3$ and $t = 2\text{ s}$, that is about $0.0003\%$.

## Takeaways

- [x] Merges converge regardless of order
- [x] Conflicts are rare enough to resolve by hand
- [ ] Measure real collision rates in the beta

import { test } from "node:test";
import assert from "node:assert/strict";
import { makeSlugger } from "../src/slug.js";

const slugs = (...titles) => { const s = makeSlugger(new Map()); return titles.map(s); };

test("matches GitHub for punctuation, underscores and spaces", () => {
  assert.deepEqual(slugs("Hello, World!", "Snake_case & co", "A  B", "Café déjà vu", "C++ / C#"),
    ["hello-world", "snake_case--co", "a--b", "café-déjà-vu", "c--c"]);
});

test("numbers repeats and avoids collisions with literal -1 headings", () => {
  assert.deepEqual(slugs("Foo", "Foo", "Foo-1", "Foo"), ["foo", "foo-1", "foo-1-1", "foo-2"]);
});

test("empty headings still get an id", () => {
  assert.deepEqual(slugs("", "!!!"), ["section", "section-1"]);
});

import { test } from "node:test";
import assert from "node:assert/strict";
import { clean } from "../src/quicklook.js";

test("nested tags can't reassemble into a live one", () => {
  for (const html of [
    '<me<meta>ta http-equiv="refresh" content="0;url=https://evil.example">',
    '<scr<script>ipt>alert(1)</scr</script>ipt>',
    '<ba<base>se href="https://evil.example/">',
    '<fo<form>rm action="https://evil.example"><input name=a></fo</form>rm>',
    '<if<iframe>rame src="https://evil.example">',
    '<me<me<meta>ta>ta http-equiv=refresh content=0>',
  ]) {
    const out = clean(html);
    assert.doesNotMatch(out, /<\/?(meta|script|base|form|iframe|input)\b/i, `${html} → ${out}`);
  }
});

test("handlers, styles and script links are dropped; ordinary HTML stays", () => {
  assert.equal(clean('<p onclick="x()" style="position:fixed">hi</p>'), "<p>hi</p>");
  assert.equal(clean('<a href="javascript:alert(1)">x</a>'), "<a>x</a>");
  assert.equal(clean('<img src=x onerror=alert(1)>'), '<img src="x">');
  const kept = '<details><summary>More</summary><kbd>⌘K</kbd> <a href="https://example.com">link</a></details>';
  assert.equal(clean(kept), kept);
});

test("renders Markdown to HTML", () => {
  const out = globalThis.hashtagQuickLook("---\ntitle: T\n---\n# Hello\n\n- [x] done\n\n<meta http-equiv=refresh content=0>");
  assert.match(out, /<h1[^>]*>Hello<\/h1>/);
  assert.doesNotMatch(out, /<meta/i);
});

test("handlers without a space, split script links and name= don't get through", () => {
  // Written in a way a browser reads differently from the cleaner: shown as text, not guessed at.
  assert.equal(clean('<a href="x"onclick="go()">x</a>'), '&lt;a href="x"onclick="go()">x</a>');
  assert.equal(clean('<img src="a.png"/onerror=alert(1)>'), '&lt;img src="a.png"/onerror=alert(1)>');
  for (const href of ["jav&#x61;script:alert(1)", "java&Tab;script:alert(1)", "&#106;avascript:alert(1)",
    " javascript:alert(1)", "JaVaScRiPt:alert(1)", "java\nscript:alert(1)", "data:text/html,<b>x</b>", "vbscript:x", "file:///etc/passwd"]) {
    assert.equal(clean(`<a href="${href}">x</a>`), "<a>x</a>", href);
  }
  assert.equal(clean('<img name="cookie" src="a.png">'), '<img src="a.png">');
  assert.equal(clean('<a title="a> <b x=" onmouseover=alert(1)>x</a>'), '<a title="a> &lt;b x=">x</a>');
  const fine = '<a href="mailto:a@example.com">m</a><a href="#top">t</a><img src="pics/a.png" alt="A" width="20">';
  assert.equal(clean(fine), fine);
});

// Every "<" left in the output must start a tag the cleaner wrote itself: lower-case name, then
// only name="value" pairs it allows.
const WRITTEN = /<(?:\/[a-z][a-z0-9-]*|[a-z][a-z0-9-]*(?: [^\s"'=<>\/`]+(?:="[^"<]*")?)*(?: \/)?)>/g;
function assertOnlyCleanTags(out, label) {
  const rest = out.replace(WRITTEN, "");
  assert.ok(!rest.includes("<"), `${label}: a "<" the cleaner didn't write: ${rest.slice(0, 200)}`);
  for (const tag of out.match(WRITTEN) ?? []) {
    assert.doesNotMatch(tag, /^<\/?(script|iframe|frame|object|embed|form|input|button|base|meta|link|style|svg|math)\b/, `${label}: ${tag}`);
    assert.doesNotMatch(tag, / (on[a-z]*|srcdoc|formaction|name|http-equiv|srcset)(=|\s|>)/, `${label}: ${tag}`);
    if (/ style=/.test(tag)) assert.match(tag, / style="text-align:\s?(left|right|center)"/, `${label}: ${tag}`);
    assert.doesNotMatch(tag, / (href|src)="\s*(javascript|vbscript|file|data:text)/i, `${label}: ${tag}`);
  }
}

test("a tag the cleaner can't read in full is shown as text, never passed through", () => {
  for (const html of [
    '<div x=a"b style="position:fixed;inset:0">cover</div>',
    '<div><a x=a"b href="file:///Applications/Calculator.app">open</a></div>',
    'para\n\n<div style="position:fixed;inset:0"',
    '<a href="x"onclick="go()">x</a>', '<img src="a.png"/onerror=alert(1)>', "<a href=`javascript:1` onclick=`x`>x</a>",
    '<p style = "position:fixed">', "<p style='position:fixed'>", '<p\nstyle="position:fixed"\n>', '<P STYLE="position:fixed" ONCLICK=x>',
    '</p onclick=1>', '<a href="x" / >y</a>', '<!doctype html><?x ?><![CDATA[<script>]]>', '<svg><a xlink:href="javascript:1">x</a></svg>',
    '<scr<script>ipt>alert(1)</scr</script>ipt>', '<me<meta>ta http-equiv="refresh" content="0;url=https://evil.example">',
    '<a title="a> <b x=" onmouseover=alert(1)>x</a>', '<img src="x" alt="a<b" onerror="1">', 'a <!-- <script> --> b <!-- <meta> never closed',
    '<input type="image" src="https://e.example/x" onerror=1>', '<p title=\'a"b\' onclick=1>', '<a href="&#106;avascript:1">x</a>',
  ]) {
    assertOnlyCleanTags(clean(html), html);
    // A second pass over the result must leave it safe too.
    assertOnlyCleanTags(clean(clean(html)), `twice: ${html}`);
  }
});

test("ordinary HTML and what the Markdown renderer writes come through", () => {
  const same = (html) => assert.equal(clean(html), html);
  same('<p align="center"><img src="logo.png" width="80" alt="Logo"></p>');
  same('<table>\n<tr>\n<th style="text-align:right">n</th>\n</tr>\n</table>');
  same('<h2 id="a-b">A B</h2><sup class="footnote-ref"><a href="#fn1" id="fnref1">[1]</a></sup><br /><hr>');
  same("1 &lt; 2 &amp; <code>&lt;b&gt;</code>");
  assert.equal(clean("<BR><IMG SRC=a.png ALT=x>"), '<br><img src="a.png" alt="x">');
  assert.equal(clean("a <!-- note --> b"), "a  b");
  assert.equal(clean("1 < 2 and a<b"), "1 &lt; 2 and a&lt;b");
  // A picture written into the page is one very long tag: it stays.
  const picture = `<img alt="p" src="data:image/png;base64,${"A".repeat(300_000)}">`;
  same(picture);
  const out = globalThis.hashtagQuickLook("- [x] done\n- [ ] todo\n\n| a | b |\n|:--|--:|\n| 1 | 2 |\n");
  assert.match(out, /<label>☑ done<\/label>/);
  assert.match(out, /<label>☐ todo<\/label>/);
  assert.match(out, /<th style="text-align:right">b<\/th>/);
});

test("the cleaner's work grows in step with the size of the file", () => {
  // The best of three: a pause for the machine's own reasons (a busy CI runner, a collection)
  // lengthens one reading, not all of them.
  const once = (text) => { const start = performance.now(); clean(text); return performance.now() - start; };
  const time = (text) => Math.min(once(text), once(text), once(text));
  for (const [label, make] of [
    ["unclosed tags", (n) => `<div\n${"<a ".repeat(n)}"`], ["unclosed quotes", (n) => '<a x="'.repeat(n)],
    ["mixed quotes", (n) => `<a x="'<a y='"`.repeat(n)], ["comments", (n) => "<!--".repeat(n)], ["bare <", (n) => "<".repeat(n)],
    ["far quote", (n) => `${"<a x='b ".repeat(n)}'`], ["long names", (n) => `<${"a".repeat(2000)} `.repeat(n / 500)],
  ]) {
    time(make(1000));   // warm up
    const small = time(make(40_000)), large = time(make(320_000));
    // Eight times the input. In step would be 8x; the old cleaner took 64x. The floor keeps a
    // sub-millisecond first reading from failing the ratio by noise.
    assert.ok(large < Math.max(small, 2) * 24, `${label}: ${small.toFixed(1)} ms → ${large.toFixed(1)} ms`);
  }
});

// YAML where each list holds `fan` references to the one before it: `levels` deep, it stands for
// fan^levels values in a few hundred bytes.
function aliasBomb(base, fan, levels) {
  const lines = [`k0: &k0 [${Array(fan).fill(base).join(",")}]`];
  for (let i = 1; i < levels; i++) lines.push(`k${i}: &k${i} [${Array(fan).fill(`*k${i - 1}`).join(",")}]`);
  return lines;
}

test("front matter that expands enormously is cut short", async () => {
  const { renderFrontMatter } = await import("../src/frontmatter.js");
  // Every shape of leaf, including ones that print as nothing, in every place a value is shown.
  for (const base of ["x", '""', "[]", "{}", "~", "0", '" "']) {
    for (const [fan, levels] of [[10, 8], [80, 4], [200, 4]]) {
      const lines = aliasBomb(base, fan, levels);
      const last = `*k${levels - 1}`;
      lines.push(`title: ${last}`, `tags: ${last}`, `description: ${last}`, `nested: {a: ${last}, b: [${last}, ${last}]}`);
      const yaml = lines.join("\n");
      const start = performance.now();
      const out = renderFrontMatter(yaml);
      const took = performance.now() - start;
      assert.ok(out.length < 200_000, `${base} ×${fan}^${levels}: ${yaml.length} bytes became ${out.length}`);
      // Far above what the capped walk needs (a few ms), far below what an uncapped one takes.
      assert.ok(took < 10_000, `${base} ×${fan}^${levels}: took ${Math.round(took)} ms`);
    }
  }
});

test("ordinary front matter reads as before", async () => {
  const { renderFrontMatter } = await import("../src/frontmatter.js");
  const out = renderFrontMatter("title: T\ndate: 2026-01-02\ntags: [a, b]\nauthors: [Ann, Bo]\nmeta: {k: v}\nempty: \"\"\ncount: 3");
  // The date is written the way this machine writes dates.
  const date = new Date("2026-01-02T00:00:00Z").toLocaleDateString(undefined, { year: "numeric", month: "long", day: "numeric", timeZone: "UTC" });
  assert.ok(out.includes(`<dd>${date}</dd>`), out);
  assert.match(out, /<dd>Ann, Bo<\/dd>/);
  assert.match(out, /<dd>\{k: v\}<\/dd>/);
  assert.match(out, /<dt>Count<\/dt><dd>3<\/dd>/);
  assert.match(out, /<div class="meta-title">T<\/div>/);
  assert.match(out, /<span class="tag">#a<\/span><span class="tag">#b<\/span>/);
  // A long value is cut with an ellipsis, not dropped.
  const long = renderFrontMatter(`note: ${"y".repeat(5000)}`);
  assert.ok(long.includes(`${"y".repeat(2000)}…`) && !long.includes("y".repeat(2001)));
});

test("a tag that turns the rest of the page into its own text is not let through", () => {
  for (const tag of ["title", "xmp", "plaintext", "noembed", "noframes", "noscript", "listing"]) {
    const out = clean(`<p>before</p><${tag}>inside <b>bold</b> and after`);
    assert.doesNotMatch(out, new RegExp(`<${tag}\\b`, "i"), `${tag} → ${out}`);
    assert.match(out, /<p>before<\/p>/);
    assert.match(out, /<b>bold<\/b> and after/, `${tag} → ${out}`);
  }
});

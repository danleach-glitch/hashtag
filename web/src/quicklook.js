// Quick Look renderer: runs in a JSContext inside the Quick Look extension (no DOM, and Quick Look
// shows HTML with scripts off), so it turns Markdown into finished HTML in one call.
import MarkdownIt from "markdown-it";
import footnote from "markdown-it-footnote";
import taskLists from "markdown-it-task-lists";
import frontMatter from "markdown-it-front-matter";
import anchor from "markdown-it-anchor";
import { alert } from "@mdit/plugin-alert";
import { makeSlugger } from "./slug.js";
import { renderFrontMatter } from "./frontmatter.js";

let frontMatterRaw = "";
const counts = new Map();
const md = new MarkdownIt({ html: true, linkify: true, typographer: true })
  .use(footnote)
  .use(taskLists, { enabled: false, label: true })
  .use(frontMatter, (fm) => { frontMatterRaw = fm; })
  .use(anchor, { slugify: makeSlugger(counts), tabIndex: false })
  .use(alert);

// Scripts don't run in Quick Look and the page's policy blocks loading, forms and <base>; this is the
// second layer. The HTML is read once, left to right. Every "<" is either the start of a tag this
// code can read in full, which it writes out again from its parts (keeping only harmless
// attributes), or it becomes "&lt;". Nothing else puts a "<" in the result, so pieces can't join
// up into a tag, and a tag written in a way this code doesn't understand is shown as text.
const BLOCKED = new Set(["script", "iframe", "frame", "frameset", "object", "embed", "applet", "form", "input",
  "button", "select", "textarea", "base", "meta", "link", "style", "svg", "math", "template", "portal",
  // These make everything after them their own text (or hide it) until a closing tag that may never come.
  "title", "xmp", "plaintext", "noembed", "noframes", "noscript", "listing"]);
const DROPPED = /^(on.*|style|srcdoc|formaction|name|http-equiv|srcset|background|ping)$/i;
const ADDRESS = /^(href|src|action|xlink:href|poster|cite)$/i;
// Reading a tag that turns out not to be one is wasted work. A file made of such tags could make
// that work grow with the square of its size, so it is counted: after this many characters, a
// quoted value longer than SHORT_VALUE is no longer read. (A long value is usually a picture
// written into the page, which is read once and isn't wasted.)
const WASTE_ALLOWED = 8_000_000, SHORT_VALUE = 4000;
const NAME = /[a-z][a-z0-9-]*/iy;
const SPACE = /\s*/y;
const ATTR_NAME = /[^\s"'=<>\/`]+/y;
const BARE_VALUE = /[^\s"'=<>`]+/y;
const NAMED = { colon: ":", tab: "\t", newline: "\n", amp: "&", lt: "<", gt: ">", quot: '"', apos: "'" };
const decode = (s) => s.replace(/&(?:#x([0-9a-f]+)|#(\d+)|([a-z]+));?/gi, (m, hex, dec, name) => {
  if (name) return NAMED[name.toLowerCase()] ?? m;
  const code = parseInt(hex ?? dec, hex ? 16 : 10);
  return code > 0 && code <= 0x10ffff ? String.fromCodePoint(code) : "";
});
// A link or picture may point at the web, at mail or at a place on this page: nothing that runs.
const safeAddress = (value) => {
  // As a browser reads it: entities decoded, then tabs, line breaks and control characters ignored.
  const url = decode(value).replace(/[\u0000- \u007f-\u009f]/g, "");
  const scheme = /^([a-z][a-z0-9+.-]*):/i.exec(url)?.[1].toLowerCase();
  return !scheme || ["http", "https", "mailto", "tel"].includes(scheme) || /^data:image\/(png|jpe?g|gif|webp);/i.test(url);
};
// Table columns are aligned with a style; nothing else may carry one.
const SAFE_STYLE = /^text-align:\s?(left|right|center)$/i;

// Reads the tag that starts at `at`. Gives back what to write for it and where it ends, or null
// when the text there isn't a complete, plainly written tag. `state` carries what has been learnt
// about the whole text so far.
function readTag(html, at, state) {
  const closing = html[at + 1] === "/";
  NAME.lastIndex = at + (closing ? 2 : 1);
  const name = NAME.exec(html)?.[0].toLowerCase();
  if (!name) return null;
  let pos = NAME.lastIndex;
  const skipSpace = () => { SPACE.lastIndex = pos; SPACE.exec(html); pos = SPACE.lastIndex; };
  const fail = () => { state.waste += pos - at; return null; };
  const attrs = [];
  let checkbox = false, checked = false, selfClosing = false;
  for (;;) {
    skipSpace();
    if (html[pos] === ">") { pos += 1; break; }
    if (html[pos] === "/" && html[pos + 1] === ">") { selfClosing = true; pos += 2; break; }
    // A closing tag has no attributes.
    if (closing) return fail();
    ATTR_NAME.lastIndex = pos;
    const attr = ATTR_NAME.exec(html)?.[0];
    if (!attr) return fail();
    pos = ATTR_NAME.lastIndex;
    let value;
    const afterName = pos;
    skipSpace();
    if (html[pos] === "=") {
      pos += 1;
      skipSpace();
      const quote = html[pos];
      if (quote === '"' || quote === "'") {
        // If this kind of quote has already been looked for from further back and not found,
        // there is none ahead either.
        if (state.none[quote]) return fail();
        const close = html.indexOf(quote, pos + 1);
        if (close < 0) { state.none[quote] = true; return fail(); }
        if (state.waste > WASTE_ALLOWED && close - pos > SHORT_VALUE) return fail();
        value = html.slice(pos + 1, close);
        pos = close + 1;
      } else {
        BARE_VALUE.lastIndex = pos;
        value = BARE_VALUE.exec(html)?.[0];
        if (value === undefined) return fail();
        pos = BARE_VALUE.lastIndex;
      }
    } else {
      pos = afterName;
    }
    // After an attribute comes a space or the end of the tag: anything else (a stray quote, say)
    // means a browser would read this differently from us.
    if (pos >= html.length || !/[\s\/>]/.test(html[pos])) return fail();
    const lower = attr.toLowerCase();
    if (lower === "type" && value?.toLowerCase() === "checkbox") checkbox = true;
    if (lower === "checked") checked = true;
    if (DROPPED.test(attr) && !(lower === "style" && value !== undefined && SAFE_STYLE.test(value.trim()))) continue;
    if (value === undefined) { attrs.push(` ${lower}`); continue; }
    if (ADDRESS.test(attr) && !safeAddress(value)) continue;
    attrs.push(` ${lower}="${value.replaceAll('"', "&quot;").replaceAll("<", "&lt;")}"`);
  }
  // Task lists: a tick the reader can see, since the checkbox itself can't be shown.
  if (name === "input" && checkbox) return { end: pos, out: checked ? "☑" : "☐" };
  if (BLOCKED.has(name)) return { end: pos, out: "" };
  if (closing) return { end: pos, out: `</${name}>` };
  return { end: pos, out: `<${name}${attrs.join("")}${selfClosing ? " /" : ""}>` };
}

export function clean(html) {
  let out = "";
  let from = 0;
  let commentsMayClose = true;
  const state = { waste: 0, none: {} };
  for (;;) {
    const lt = html.indexOf("<", from);
    if (lt < 0) return out + html.slice(from);
    out += html.slice(from, lt);
    // A comment is left out whole. Once one is found with no end, the rest aren't searched for.
    if (commentsMayClose && html.startsWith("<!--", lt)) {
      const close = html.indexOf("-->", lt + 4);
      if (close >= 0) { from = close + 3; continue; }
      commentsMayClose = false;
    }
    const tag = readTag(html, lt, state);
    if (tag) { out += tag.out; from = tag.end; } else { out += "&lt;"; from = lt + 1; }
  }
}

// Wide tables scroll, as in the app.
md.renderer.rules.table_open = (tokens, idx, options, env, self) =>
  `<div class="table-wrap">${self.renderToken(tokens, idx, options)}`;
md.renderer.rules.table_close = () => "</table></div>";

globalThis.hashtagQuickLook = (text) => {
  frontMatterRaw = "";
  counts.clear();
  const body = clean(md.render(String(text)));
  return renderFrontMatter(frontMatterRaw) + body;
};

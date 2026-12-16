// Hashtag renderer: runs inside the app's WKWebView.
// Swift calls window.hashtag.*; the page talks back through
// window.webkit.messageHandlers.hashtag.postMessage({type, ...}).

import MarkdownIt from "markdown-it";
import footnote from "markdown-it-footnote";
import taskLists from "markdown-it-task-lists";
import frontMatter from "markdown-it-front-matter";
import anchor from "markdown-it-anchor";
import { tex } from "@mdit/plugin-tex";
import { alert } from "@mdit/plugin-alert";

const post = (msg) => {
  // The tests listen here to what the page tells the app.
  try { window.hashtag?.tap?.(msg); } catch { /* a test's own mistake */ }
  try { window.webkit.messageHandlers.hashtag.postMessage(msg); } catch { /* browser preview */ }
};

window.addEventListener("error", (e) => post({ type: "log", message: `${e.message} (${e.filename}:${e.lineno})` }));
// A picture in the document that fails to load (a missing file, no connection) gets the same
// labelled placeholder as one that was never asked for.
document.addEventListener("error", (e) => {
  const img = e.target;
  if (!(img instanceof HTMLImageElement) || !img.closest("#content") || img.classList.contains("remote-blocked")) return;
  labelUnloaded(img, "Image not found", "Image not loaded: the file is missing or couldn't be fetched");
}, true);
window.addEventListener("unhandledrejection", (e) => post({ type: "log", message: `Unhandled: ${e.reason?.message || e.reason}` }));
document.addEventListener("securitypolicyviolation", (e) => post({ type: "log", message: `CSP blocked ${e.blockedURI} (${e.violatedDirective})` }));

// ---------- Markdown pipeline ----------

let frontMatterRaw = null;

import { makeSlugger } from "./slug.js";
import { escapeHTML, renderFrontMatter } from "./frontmatter.js";

const slugCounts = new Map();
const slugify = makeSlugger(slugCounts);


// The reader's own cards (code, maths, diagrams, front matter) are written with this mark, made
// up afresh each time the page loads. A document can write the same class names by hand but
// can't know the mark, which is how sanitize() tells the reader's markup from a forgery.
const OWN = [...crypto.getRandomValues(new Uint32Array(4))].map((n) => n.toString(36)).join("");
const OWN_ATTR = ` data-own="${OWN}"`;

// Maths is written out as its TeX in a card of the reader's own, typeset later (enhance).
const TEX = {
  delimiters: "all",
  mathFence: true,
  render: (content, displayMode) => displayMode
    ? `<div${OWN_ATTR} class="math math-display" data-tex="${escapeHTML(content)}">${escapeHTML(content)}</div>`
    : `<span${OWN_ATTR} class="math math-inline" data-tex="${escapeHTML(content)}">${escapeHTML(content)}</span>`,
};

const md = new MarkdownIt({ html: true, linkify: true, typographer: true })
  .use(footnote)
  .use(taskLists, { enabled: false, label: true })
  .use(frontMatter, (fm) => { frontMatterRaw = fm; })
  .use(anchor, { slugify, tabIndex: false })
  .use(alert)
  .use(tex, TEX);

// Link previews use their own instance, so peeking never disturbs the open document's heading ids
// or front matter.
const mdPeek = new MarkdownIt({ html: true, linkify: true, typographer: true })
  .use(footnote)
  .use(taskLists, { enabled: false, label: true })
  .use(frontMatter, () => {})
  .use(alert)
  .use(tex, TEX);

// Source line numbers on block elements, for editor ↔ preview scroll sync.
for (const rule of ["paragraph_open", "heading_open", "blockquote_open", "bullet_list_open",
  "ordered_list_open", "list_item_open", "table_open", "hr", "html_block"]) {
  const orig = md.renderer.rules[rule];
  md.renderer.rules[rule] = (tokens, idx, options, env, self) => {
    if (tokens[idx].map) tokens[idx].attrSet("data-line", String(tokens[idx].map[0]));
    return orig ? orig(tokens, idx, options, env, self) : self.renderToken(tokens, idx, options);
  };
}

// Fenced code: mermaid → diagram placeholder, everything else → code card.
md.renderer.rules.fence = (tokens, idx) => {
  const t = tokens[idx];
  const lang = (t.info || "").trim().split(/\s+/)[0].toLowerCase();
  const line = t.map ? ` data-line="${t.map[0]}"` : "";
  if (lang === "mermaid") {
    return `<div${OWN_ATTR} class="mermaid-block"${line}><pre class="mermaid-src">${escapeHTML(t.content)}</pre></div>`;
  }
  const label = lang ? `<span class="code-lang">${escapeHTML(lang)}</span>` : "<span></span>";
  return `<div${OWN_ATTR} class="code-block"${line}><div class="code-bar">${label}` +
    `<button class="copy" type="button" title="Copy code">Copy</button></div>` +
    `<pre><code class="${lang ? "language-" + escapeHTML(lang) : ""}">${escapeHTML(t.content)}</code></pre></div>`;
};

// Wrap tables so wide ones scroll instead of breaking the layout.
md.renderer.rules.table_open = ((orig) => (tokens, idx, options, env, self) => {
  return `<div class="table-wrap">${orig(tokens, idx, options, env, self)}`;
})(md.renderer.rules.table_open);
md.renderer.rules.table_close = () => "</table></div>";

// ---------- Lazy assets ----------

const loaded = new Map();
function loadScript(src) {
  if (!loaded.has(src)) {
    loaded.set(src, new Promise((resolve, reject) => {
      const s = document.createElement("script");
      s.src = src; s.onload = resolve; s.onerror = reject;
      document.head.appendChild(s);
    }));
  }
  return loaded.get(src);
}
function loadCSS(href) {
  if (document.querySelector(`link[href="${href}"]`)) return;
  const l = document.createElement("link");
  l.rel = "stylesheet"; l.href = href;
  document.head.appendChild(l);
}

// Enhanced output (highlighted code, typeset maths, diagram SVG) keyed by its source, so a re-render
// after a keystroke only does the work for blocks that actually changed.
const enhanced = new Map();
const remember = (key, html) => {
  if (enhanced.size > 800) enhanced.clear();
  enhanced.set(key, html);
};
const codeKey = (el) => `code\0${el.className}\0${el.textContent}`;
const mathKey = (el) => `math\0${el.classList.contains("math-display")}\0${el.dataset.tex}`;
const diagramKey = (src) => `mermaid\0${mermaidThemeName()}\0${currentRemoteImages}\0${src}`;

// Fill in whatever is cached before the fragment reaches the page, so unchanged blocks never flash.
function applyCached(root) {
  for (const el of root.querySelectorAll(".code-block code")) {
    const html = enhanced.get(codeKey(el));
    if (html !== undefined) { el.innerHTML = html; el.classList.add("hljs", "done"); }
  }
  for (const el of root.querySelectorAll(".math")) {
    const html = enhanced.get(mathKey(el));
    if (html !== undefined) { el.innerHTML = html; el.classList.add("done"); }
  }
  for (const block of root.querySelectorAll(".mermaid-block")) {
    const src = block.querySelector(".mermaid-src")?.textContent;
    const svg = src && enhanced.get(diagramKey(src));
    // (Kept as cleaned nodes, not text: text would be parsed again, after the cleaning.)
    if (svg) { block.dataset.src = src; block.replaceChildren(svg.cloneNode(true)); block.classList.add("done"); }
  }
}

async function enhance(root, gen) {
  const codes = root.querySelectorAll(".code-block code:not(.done)");
  if (codes.length) {
    await loadScript("hashtag-app:///web/highlight.js");
    if (gen !== renderGen) return;
    const missing = [];
    codes.forEach((el) => {
      const key = codeKey(el);
      if (window.hljsHighlight(el) === "missing") missing.push([el, key]);
      else remember(key, el.innerHTML);
    });
    if (missing.length) {
      await loadScript("hashtag-app:///web/highlight-all.js");
      if (gen !== renderGen) return;
      for (const [el, key] of missing) {
        window.hljsHighlightAll(el);
        remember(key, el.innerHTML);
      }
    }
  }

  const maths = root.querySelectorAll(".math:not(.done)");
  if (maths.length) {
    await loadKaTeX();
    if (gen !== renderGen) return;
    typeset(maths);
  }

  const diagrams = root.querySelectorAll(".mermaid-block:not(.done)");
  if (diagrams.length) {
    await loadScript("hashtag-app:///web/mermaid.min.js");
    if (gen !== renderGen) return;
    await renderMermaid(diagrams, gen);
  }
}

function loadKaTeX() {
  loadCSS("hashtag-app:///web/katex/katex.min.css");
  return loadScript("hashtag-app:///web/katex/katex.min.js");
}

function typeset(maths) {
  maths.forEach((el) => {
    const key = mathKey(el);
    try {
      window.katex.render(el.dataset.tex, el, {
        displayMode: el.classList.contains("math-display"), throwOnError: false, output: "htmlAndMathml",
      });
      el.classList.add("done");
      remember(key, el.innerHTML);
    } catch (e) { el.classList.add("math-error"); el.title = String(e); }
  });
}

const mermaidThemeName = () => (currentTheme() === "dark" ? "dark" : "neutral");

let mermaidTheme = null;
let diagramSeq = 0;
async function renderMermaid(blocks, gen) {
  const theme = mermaidThemeName();
  if (mermaidTheme !== theme) {
    const css = getComputedStyle(document.documentElement);
    window.mermaid.initialize({
      startOnLoad: false, theme, securityLevel: "strict",
      // Settings a diagram may not change for itself: Mermaid's own list, plus its style sheet.
      secure: ["secure", "securityLevel", "startOnLoad", "maxTextSize", "suppressErrorRendering", "maxEdges", "themeCSS", "fontFamily", "altFontFamily"],
      fontFamily: css.getPropertyValue("--font-ui"),
      // Mermaid's light theme shades a box's edge from one pale grey to another, close to the box
      // itself, and its shadow is pale too: on a white page the boxes look flat. Darker greys
      // (its own border colour) and a soft dark shadow keep the shading and make it show.
      themeVariables: theme === "dark" ? {} : {
        gradientStart: "#8f8f8f", gradientStop: "#bdbdbd", dropShadow: "drop-shadow(1px 2px 2px rgba(0, 0, 0, 0.16))",
      },
    });
    mermaidTheme = theme;
  }
  for (const block of blocks) {
    const src = block.querySelector(".mermaid-src")?.textContent ?? block.dataset.src;
    if (!src) continue;
    block.dataset.src = src;
    try {
      const id = `hashtag-mermaid-${++diagramSeq}`;
      const { svg } = await window.mermaid.render(id, src);
      if (gen !== renderGen) return;
      // Mermaid draws what the document wrote, so its drawing is cleaned like the document.
      const template = document.createElement("template");
      template.innerHTML = svg;
      sanitize(template.content, currentRemoteImages, id);
      remember(diagramKey(src), template.content.cloneNode(true));
      block.replaceChildren(template.content);
      block.classList.remove("mermaid-error");
      block.classList.add("done");
    } catch (e) {
      block.classList.add("mermaid-error");
      block.innerHTML = `<div class="mermaid-msg">Diagram error: ${escapeHTML(String(e.message || e))}</div>` +
        `<pre class="mermaid-src">${escapeHTML(src)}</pre>`;
      document.querySelectorAll('[id^="dhashtag-mermaid-"]').forEach((n) => n.remove());
    }
  }
}

// ---------- Rendering ----------

let renderGen = 0;
let currentRemoteImages = true;
let lastMarkdown = null;
const article = () => document.getElementById("content");

// Markup a document may not carry into the reader: anything that runs, navigates, embeds
// another page, or changes how relative links resolve. Everything else in raw HTML is kept.
// (The four at the end animate a drawing's attributes, which could point one at the web after
// it has been checked.)
const BLOCKED = "script, iframe, frame, frameset, object, embed, applet, form, meta, base, link, style, portal";
// Attributes that open a layer above the page (a popover, a dialog), or take the keyboard, or
// let the document be typed into.
const BLOCKED_ATTRS = new Set(["popover", "popovertarget", "popovertargetaction", "command", "commandfor", "closedby", "autofocus", "contenteditable"]);
const BLOCKED_IN_DRAWINGS = new Set(["animate", "set", "animatemotion", "animatetransform"]);

// Addresses are judged the way the page will read them: by its own URL parser, which ignores
// the same tabs, line breaks and leading control characters the loader does. A value the parser
// won't take as a whole address ("a.png", "#part", "my notes: draft.md") is relative: it names
// something beside the document.
const absoluteURL = (value) => { try { return new URL(value); } catch { return null; } };
const LINK_PROTOCOLS = new Set(["http:", "https:", "mailto:", "tel:", "sms:", "facetime:", "hashtag:", "hashtag-file:", "file:"]);
const LOCAL_PROTOCOLS = new Set(["hashtag-file:", "hashtag-app:", "blob:"]);

function mayLink(value) {
  const url = absoluteURL(value);
  return !url || LINK_PROTOCOLS.has(url.protocol) || /^data:image\//i.test(url.href);
}

// Where something a tag loads (a picture, a poster, a sound) would come from:
// "local", "remote", "data" (written into the page) or "no" (not something to load at all).
function loadKind(value) {
  // "//host/a.png" has no scheme of its own; it is meant for the web.
  if (/^[\s\u0000-\u001f]*[\\/]{2}/.test(value)) return "remote";
  const url = absoluteURL(value);
  if (!url) return "local";
  if (url.protocol === "http:" || url.protocol === "https:") return "remote";
  if (LOCAL_PROTOCOLS.has(url.protocol)) return "local";
  if (url.protocol === "data:") return /^data:(image|audio|video)\//i.test(url.href) ? "data" : "no";
  return "no";
}
const mayLoad = (value, remoteImages) => {
  const kind = loadKind(value);
  return kind === "local" || kind === "data" || (kind === "remote" && remoteImages);
};
const LOADS = new Set(["src", "poster", "background", "data"]);

// Inline styles are read from the parsed declaration, never from the text, so escapes and
// comments hide nothing; only these properties are kept, and the attribute is written again
// from what was kept. None of them can load anything or take an element out of the flow of the
// document (no position, no transform, and no background picture: a background-image is kept
// only when it is gradients and nothing else, which are drawn, not loaded).
const STYLE_OK = new RegExp("^(?:" + [
  "color", "background-color", "background-image", "opacity", "display", "float", "clear", "box-sizing", "vertical-align",
  "(?:min-|max-)?(?:width|height)", "aspect-ratio", "object-fit",
  "margin-(?:top|right|bottom|left)", "padding-(?:top|right|bottom|left)",
  "border-(?:top|right|bottom|left)-(?:width|style|color)", "border-(?:top|bottom)-(?:left|right)-radius",
  "border-collapse", "border-spacing", "-webkit-border-(?:horizontal|vertical)-spacing", "table-layout", "caption-side",
  "text-align", "text-align-last", "text-indent", "text-transform", "text-decoration-(?:line|style|color|thickness)", "text-underline-offset",
  "white-space", "white-space-collapse", "text-wrap-mode", "text-wrap-style", "word-break", "overflow-wrap", "word-spacing", "letter-spacing", "line-height",
  "font-(?:size|weight|style|family|stretch|width)", "font-variant-[a-z-]+",
  "list-style-(?:type|position)", "overflow-(?:x|y)", "column-(?:count|width|gap)", "row-gap",
  "flex-(?:direction|wrap|grow|shrink|basis)", "align-(?:items|self|content)", "justify-(?:items|self|content)", "order",
  "grid-template-(?:columns|rows)", "grid-auto-(?:flow|columns|rows)", "grid-(?:column|row)-(?:start|end)",
  // Drawings.
  "fill", "fill-opacity", "fill-rule", "stroke", "stroke-(?:width|opacity|dasharray|dashoffset|linecap|linejoin|miterlimit)",
  "text-anchor", "dominant-baseline", "stop-color", "stop-opacity",
].join("|") + ")$");
const STYLE_VALUE_BAD = /url\(|image-set\(|image\(|cross-fade\(|element\(|paint\(|var\(|env\(|attr\(|expression\(/i;

// (WebKit takes longer to count and to index a declaration the more custom properties it has,
// so the count is read once, and sanitize() drops a style too long to be a real one unread.)
const STYLE_LIMIT = 4000;
const ATTRIBUTE_LIMIT = 200;
const ONLY_GRADIENTS = /^(?:(?:repeating-)?(?:linear|radial|conic)-gradient\((?:[^()]|\([^()]*\))*\)(?:,\s*)?)+$/;
function safeStyle(el) {
  const style = el.style;
  const kept = [];
  const count = style.length;
  for (let i = 0; i < count; i++) {
    const property = style[i];
    if (!STYLE_OK.test(property)) continue;
    const value = style.getPropertyValue(property);
    if (!value || STYLE_VALUE_BAD.test(value)) continue;
    if (property === "background-image" && !ONLY_GRADIENTS.test(value)) continue;
    kept.push(`${property}: ${value}${style.getPropertyPriority(property) ? " !important" : ""}`);
  }
  return kept.join("; ");
}

// In a drawing, an attribute such as fill or filter may point at a shape in the same drawing,
// "url(#name)", and nowhere else. A backslash has no business there (it is how "url" is disguised).
// Nor has any other way of naming a picture (image-set takes a bare string, with no "url").
const drawingAttributeIsSafe = (value) => !value.includes("\\") && !/image-set\(|image\(|cross-fade\(|element\(|paint\(|src\(/i.test(value)
  && (value.match(/url\([^)]*\)?/gi) ?? []).every((use) => /^url\(\s*["']?#/i.test(use));

// Class names and attributes the reader styles or acts on. Outside the reader's own cards they
// are taken off: a hand-written "code-block" would get a working Copy button, "folded-away"
// would hide text, and data-tex would put words in a copy that were never on the page.
const RESERVED_CLASS = /^(?:code-|copy$|math|mermaid|meta(?:-|$)|tag$|katex|hljs|done$|fold|doc-stats$|remote-blocked$|peek|lightbox|zoomable$)/;
const RESERVED_ATTRS = ["data-own", "data-tex", "data-src", "data-remote", "data-named", "data-noalt", "data-unloaded"];

// A diagram's own style sheet, kept only as far as it is what Mermaid writes: rules for the
// drawing itself (every selector begins with its id) and its animations, loading nothing.
// (url(#name) and url("#name") point inside the drawing; the browser writes the quoted form.)
const CSS_LOADS = /\\|@import|url\((?!\s*["']?#)|image-set\(|image\(|cross-fade\(|element\(|paint\(|src\(/i;
function diagramCSS(text, id) {
  const sheet = new CSSStyleSheet();
  try { sheet.replaceSync(text); } catch { return ""; }
  const within = (selector) => selector.split(",").every((part) => part.trim().startsWith(`#${id}`));
  return [...sheet.cssRules].filter((rule) => !CSS_LOADS.test(rule.cssText)
    && ((rule instanceof CSSStyleRule && within(rule.selectorText)) || rule instanceof CSSKeyframesRule))
    .map((rule) => rule.cssText).join("\n");
}

// `diagram`: the id of a drawing Mermaid made, when that is what is being cleaned. Its style
// sheet is kept (see diagramCSS) and its inline styles are Mermaid's layout, so they are kept
// unless they could load something; everything else is treated as in a document.
// The placeholder for a picture that isn't shown. With no description of its own it would be an
// empty box, so it gets a label (marked, so a copy doesn't take the label for the document's
// words); the reason goes in the tooltip, after the author's own if there is one.
function labelUnloaded(el, label, reason) {
  el.classList.add("remote-blocked");
  if (el.localName === "img" && !(el.getAttribute("alt") || "").trim()) { el.alt = label; el.dataset.noalt = ""; }
  const title = (el.getAttribute("title") || "").trim();
  // (The author's own tooltip is kept aside too, so an exported page can have it back.)
  el.dataset.unloaded = title;
  el.title = title ? `${title} · ${reason}` : reason;
}

function sanitize(fragment, remoteImages, diagram = null) {
  fragment.querySelectorAll(diagram ? BLOCKED.replace(", style", "") : BLOCKED).forEach((el) => el.remove());
  let own = null;
  for (const el of fragment.querySelectorAll("*")) {
    const html = el.namespaceURI === "http://www.w3.org/1999/xhtml";
    if (diagram && el.localName === "style") { el.textContent = diagramCSS(el.textContent, diagram); continue; }
    // A dialog sits above the page; what it says is kept as an ordinary block.
    if (html && el.localName === "dialog") {
      const block = document.createElement("div");
      while (el.firstChild) block.append(el.firstChild);
      el.replaceWith(block);
      continue;
    }
    // More attributes than any real element has: reading them one by one gets slower with each,
    // so the element is swapped for a bare one of the same kind, keeping what is inside it.
    if (el.attributes.length > ATTRIBUTE_LIMIT) {
      const bare = document.createElementNS(el.namespaceURI, el.localName);
      while (el.firstChild) bare.append(el.firstChild);
      el.replaceWith(bare);
      continue;
    }
    // Elements come in document order, so everything inside one of the reader's cards follows it.
    if (el.getAttribute("data-own") === OWN) { own = el; el.removeAttribute("data-own"); }
    else if (!own?.contains(el)) {
      own = null;
      for (const name of RESERVED_ATTRS) el.removeAttribute(name);
      if (el.hasAttribute("class")) {
        const kept = [...el.classList].filter((name) => !RESERVED_CLASS.test(name));
        if (kept.length) el.setAttribute("class", kept.join(" ")); else el.removeAttribute("class");
      }
    }
    if (!html && BLOCKED_IN_DRAWINGS.has(el.localName.toLowerCase())) { el.remove(); continue; }
    for (const attr of [...el.attributes]) {
      const name = attr.name.toLowerCase();
      const value = attr.value;
      let keep = true;
      if (name.startsWith("on") || BLOCKED_ATTRS.has(name) || name === "formaction" || name === "srcdoc" || name === "http-equiv") keep = false;
      // A named picture or form can stand in for the page's own objects; only anchors keep a name.
      else if (name === "name") keep = el.localName === "a";
      else if (name === "href" || name === "xlink:href") {
        // Inside a drawing, href loads something (<image>, <use>); elsewhere it's a link.
        const loads = !html && el.localName !== "a";
        keep = loads ? mayLoad(value, remoteImages) : mayLink(value);
      } else if (name === "action") keep = mayLink(value);
      // A remote picture with remote images off is handled below (it leaves a placeholder).
      else if (LOADS.has(name)) keep = loadKind(value) !== "no";
      else if (name === "srcset" || name === "imagesrcset") {
        // "a.png 1x, b.png 2x": keep the ones that may load.
        const parts = value.split(",").map((part) => part.trim()).filter((part) => part && mayLoad(part.split(/\s+/)[0], remoteImages));
        if (parts.length) el.setAttribute(attr.name, parts.join(", ")); else keep = false;
      } else if (name === "style" && diagram) keep = !CSS_LOADS.test(value);
      else if (name === "style") {
        const style = value.length > STYLE_LIMIT ? "" : safeStyle(el);
        if (style) el.setAttribute(attr.name, style); else keep = false;
      } else if (!html) keep = drawingAttributeIsSafe(value);
      if (!keep) el.removeAttribute(attr.name);
    }
  }
  // Pictures and media from the web that won't be fetched: all of them when remote images are
  // off, and always those over plain http, which the page's policy refuses. A picture leaves a
  // placeholder that says why, instead of a broken image.
  for (const el of fragment.querySelectorAll("[src], [poster], [background], [data]")) {
    for (const attr of ["src", "poster", "background", "data"]) {
      if (!el.hasAttribute(attr)) continue;
      const value = el.getAttribute(attr);
      if (loadKind(value) !== "remote") continue;
      const insecure = absoluteURL(value)?.protocol === "http:";
      if (remoteImages && !insecure) continue;
      if (el.localName === "img" || attr === "poster") {
        el.dataset.remote = value;
        labelUnloaded(el, remoteImages ? "Image not loaded (http address)" : "Image not loaded (remote images are off)", remoteImages
          ? "Image not loaded: its address starts with http://, and Hashtag only loads images over https"
          : "Image not loaded: to load images from the web, switch on Settings → Reading → Load remote images");
      }
      el.removeAttribute(attr);
    }
  }
}

function render({ markdown, baseURL, preserveScroll, remoteImages = true, anchor = null, restoreLine = -1, docKey = "" }) {
  // The same document written again (live reload) keeps an open link preview, if its link is
  // still there afterwards: otherwise a preview would vanish each time an agent saves the file.
  const sameLinks = (root, raw) => [...root.querySelectorAll("a[href]")].filter((a) => a.getAttribute("href") === raw);
  const peeking = docKey === currentDoc && preserveScroll && peek.link
    ? { raw: peek.raw, nth: sameLinks(article(), peek.raw).indexOf(peek.link) } : null;
  // A scroll position still waiting to be reported belongs to the document that is leaving.
  if (docKey !== currentDoc) {
    currentDoc = docKey; clearTimeout(scrollTimer); closeLightbox();
  }
  // The app forgets the current section whenever it changes document, including to one shown
  // only in the editor, which this page never hears about. So it is told after every render,
  // not only when the section has changed.
  activeHeading = undefined;
  // The link a preview hangs from is about to be replaced.
  if (!peeking) closePeek();
  const gen = ++renderGen;
  // Until this render has settled (diagrams sized, position restored), scrolling isn't the reader's
  // doing, so it isn't reported: otherwise a slow page would overwrite the remembered place with line 0.
  if (!preserveScroll) settled = false;
  const scrollY = window.scrollY;
  frontMatterRaw = null;
  slugCounts.clear();
  lastMarkdown = markdown;

  if (baseURL) {
    let base = document.querySelector("base");
    if (!base) { base = document.createElement("base"); document.head.prepend(base); }
    base.href = baseURL;
  }

  currentRemoteImages = remoteImages;
  const body = md.render(markdown);
  const el = article();
  // Parse into an inert template first, so nothing in the document runs or loads before it's cleaned.
  const template = document.createElement("template");
  template.innerHTML = renderFrontMatter(frontMatterRaw).replace(/^<section/, `<section${OWN_ATTR}`) + body;
  sanitize(template.content, remoteImages);
  // Headings written as raw HTML have no id; give them one so the outline can reach them.
  for (const h of template.content.querySelectorAll("h1, h2, h3, h4, h5, h6")) {
    if (!h.id) h.id = slugify(h.textContent);
  }
  applyCached(template.content);
  addFoldButtons(template.content);
  const focused = peeking && document.activeElement === peek.link;
  el.replaceChildren(template.content);
  if (peeking) {
    // The same link in the new copy: the one with that address, counted from the top.
    const link = peeking.nth >= 0 ? sameLinks(el, peeking.raw)[peeking.nth] : null;
    if (link) peek.link = link; else closePeek();
    // A preview reached with Tab hangs from the focused link; the keyboard stays with it.
    if (link && focused) link.focus({ preventScroll: true });
  }
  headings = [...el.querySelectorAll("h1, h2, h3, h4, h5, h6")];
  el.querySelectorAll("img").forEach(markZoomable);
  el.classList.toggle("empty", !markdown.trim());
  applyFolds(false);
  showStats(el);

  if (preserveScroll) window.scrollTo(0, scrollY); else window.scrollTo(0, 0);
  const replacePeek = () => {
    if (!peeking || !peek.card || !peek.link?.isConnected) return;
    peek.link.setAttribute("aria-describedby", PEEK_TITLE);
    peek.card.classList.remove("above");
    placePeek(peek.card, peek.link);
  };
  replacePeek();
  sendTOC();
  const settle = () => {
    if (gen !== renderGen) return;
    if (preserveScroll) window.scrollTo(0, scrollY);
    // Jump to the anchor once diagrams and maths have their final size.
    if (anchor) scrollToHeading(anchor, "instant");
    else if (!preserveScroll && restoreLine > 0) scrollToLine(restoreLine);
    // Diagrams and maths have their final size now; the link may have moved.
    replacePeek();
    updateProgress();
    settled = true;
    if (search.query) runSearch(search.query, false);
    post({ type: "rendered" });
  };
  enhance(el, gen).then(settle, (e) => { post({ type: "log", message: `enhance: ${e}` }); settle(); });
}

// The document's headings, found once per render rather than on every scroll event.
let headings = [];
function sendTOC() {
  const items = headings.map((h) => ({
    id: h.id, level: Number(h.tagName[1]), text: h.textContent.trim(),
  }));
  post({ type: "toc", items });
  updateActiveHeading();
}

let activeHeading = null;
let settled = true;
function updateActiveHeading() {
  // Headings inside a collapsed section aren't on screen, so they can't be the current one.
  let current = null;
  for (const h of headings) {
    if (h.classList.contains("folded-away") || h.closest(".folded-away")) continue;
    if (current === null) current = h.id;
    if (h.getBoundingClientRect().top <= 96) current = h.id; else break;
  }
  if (current !== activeHeading) {
    activeHeading = current;
    post({ type: "activeHeading", id: current });
  }
}

let scrollTimer = null;
let scrollFrame = 0;
window.addEventListener("scroll", () => {
  // Once a frame is plenty for the outline and the progress bar.
  if (!scrollFrame) {
    scrollFrame = requestAnimationFrame(() => { scrollFrame = 0; updateActiveHeading(); updateProgress(); });
  }
  if (syncingFromEditor || !settled) return;
  clearTimeout(scrollTimer);
  scrollTimer = setTimeout(() => post({ type: "scrollLine", line: topSourceLine() }), 60);
}, { passive: true });

function topSourceLine() {
  const els = article().querySelectorAll("[data-line]");
  for (const el of els) {
    if (el.getBoundingClientRect().bottom > 8) return Number(el.dataset.line);
  }
  return 0;
}

let syncingFromEditor = false;
function scrollToLine(line) {
  const els = [...article().querySelectorAll("[data-line]")];
  let target = null;
  for (const el of els) {
    if (Number(el.dataset.line) <= line) target = el; else break;
  }
  if (target) reveal(target);
  syncingFromEditor = true;
  window.scrollTo({ top: target ? target.getBoundingClientRect().top + window.scrollY - 16 : 0 });
  setTimeout(() => { syncingFromEditor = false; }, 120);
}

function scrollToHeading(id, behavior = "smooth") {
  const el = document.getElementById(id) || document.getElementsByName(id)[0];
  if (!el) return;
  reveal(el);
  el.scrollIntoView({ behavior: reducedMotion() ? "instant" : behavior, block: "start" });
}

const reducedMotion = () => matchMedia("(prefers-reduced-motion: reduce)").matches;

const safeDecode = (s) => {
  try { return decodeURIComponent(s); } catch { return s; }
};

// ---------- Appearance ----------

const currentTheme = () => {
  const t = document.documentElement.dataset.theme;
  if (t === "light" || t === "dark") return t;
  return matchMedia("(prefers-color-scheme: dark)").matches ? "dark" : "light";
};

const aids = { previews: true };

/// The first block that starts in view; in the middle of a long one, that one.
function firstInView() {
  let around = null;
  for (const el of article().querySelectorAll("[data-line]")) {
    const box = el.getBoundingClientRect();
    if (!box.height) continue;
    if (box.top >= 0) return box.top < window.innerHeight ? el : around ?? el;
    if (box.bottom > 0) around = el;
  }
  return around;
}

function setAppearance({ theme, fontSize, width, font, focus, stats, progress, previews }) {
  const root = document.documentElement;
  const before = currentTheme();
  // The text is about to be laid out again: stay at the words being read, not at the same height.
  const changes = (fontSize && root.style.getPropertyValue("--font-size") !== `${fontSize}px`)
    || (width && root.dataset.width !== width) || (font && root.dataset.font !== font);
  const held = changes && settled && lastMarkdown !== null && window.scrollY > 0 ? firstInView() : null;
  const heldAt = held?.getBoundingClientRect().top;
  // Reading aids switched off in Settings.
  if (stats !== undefined) {
    root.classList.toggle("no-stats", stats === "0");
    // The open document wasn't counted while this was off.
    if (stats !== "0" && lastMarkdown !== null) showStats(article());
  }
  if (progress !== undefined) root.classList.toggle("no-progress", progress === "0");
  if (previews !== undefined) { aids.previews = previews !== "0"; if (!aids.previews) closePeek(); }
  if (theme) root.dataset.theme = theme;
  if (fontSize) root.style.setProperty("--font-size", `${fontSize}px`);
  if (width) root.dataset.width = width;
  if (font) root.dataset.font = font;
  if (focus !== undefined) root.classList.toggle("focus-mode", !!focus);
  if (held) window.scrollBy({ top: held.getBoundingClientRect().top - heldAt, behavior: "instant" });
  if (currentTheme() !== before) rerenderDiagrams();
}

matchMedia("(prefers-color-scheme: dark)").addEventListener("change", rerenderDiagrams);

function rerenderDiagrams() {
  const blocks = article().querySelectorAll(".mermaid-block");
  if (blocks.length && window.mermaid) renderMermaid(blocks, renderGen);
}

// ---------- In-document search (CSS Custom Highlight API) ----------

const search = { query: "", ranges: [], index: -1 };

function runSearch(query, jump = true, fromLine = -1) {
  search.query = query;
  search.ranges = [];
  search.index = -1;
  CSS.highlights.delete("search");
  CSS.highlights.delete("search-current");
  if (!query) { post({ type: "searchResult", count: 0, index: -1 }); return; }

  // A case-insensitive regex matches in the original text, so offsets stay right even where
  // lowercasing would change a string's length (İ → i̇).
  const needle = new RegExp(query.replace(/[.*+?^${}()|[\]\\]/g, "\\$&"), "giu");
  const walker = document.createTreeWalker(article(), NodeFilter.SHOW_TEXT, {
    acceptNode: (n) => n.parentElement.closest("script, style, .katex-mathml, svg, .doc-stats, button")
      ? NodeFilter.FILTER_REJECT : NodeFilter.FILTER_ACCEPT,
  });
  for (let node; (node = walker.nextNode());) {
    needle.lastIndex = 0;
    for (let m; (m = needle.exec(node.data));) {
      if (!m[0].length) { needle.lastIndex++; continue; }
      const r = new Range();
      r.setStart(node, m.index);
      r.setEnd(node, m.index + m[0].length);
      search.ranges.push(r);
    }
  }
  if (search.ranges.length) CSS.highlights.set("search", new Highlight(...search.ranges));
  if (jump && search.ranges.length && fromLine >= 0) {
    // Start at the first match at or after a source line (folder-search hits).
    const at = search.ranges.findIndex((r) => {
      const block = r.startContainer.parentElement?.closest("[data-line]");
      return block && Number(block.dataset.line) >= fromLine;
    });
    search.index = (at === -1 ? 0 : at) - 1;
  }
  if (jump && search.ranges.length) step(1);
  else post({ type: "searchResult", count: search.ranges.length, index: search.index });
}

function step(dir) {
  const n = search.ranges.length;
  if (!n) return;
  search.index = (search.index + dir + n) % n;
  const r = search.ranges[search.index];
  reveal(r.startContainer.parentElement);
  CSS.highlights.set("search-current", new Highlight(r));
  const rect = r.getBoundingClientRect();
  if (rect.top < 80 || rect.bottom > innerHeight - 40) {
    window.scrollTo({ top: rect.top + window.scrollY - innerHeight / 3, behavior: reducedMotion() ? "instant" : "smooth" });
  }
  post({ type: "searchResult", count: n, index: search.index });
}

// ---------- Interaction ----------

document.addEventListener("click", async (e) => {
  // The page's own parts are found by where they are (children of <body>), never by an id or
  // class alone: a document can have a heading called "Lightbox" or a div with class "peek".
  const fold = e.target.closest("button.fold");
  const foldHeading = fold?.closest("h1, h2, h3, h4, h5, h6");
  if (foldHeading) { toggleFold(foldHeading); return; }
  if (lightbox?.contains(e.target)) { lightboxClick(e); return; }
  const peekCard = e.target.closest("body > .peek");
  if (peekCard) {
    e.preventDefault();
    if (peek.href) post({ type: "link", href: peek.href, raw: peek.raw });
    closePeek();
    return;
  }
  const img = e.target.closest("img");
  if (viewable(img)) {
    openLightbox(img);
    return;
  }
  const copy = e.target.closest("button.copy");
  if (copy) {
    const code = copy.closest(".code-block").querySelector("code").textContent;
    post({ type: "copy", text: code });
    copy.textContent = "Copied";
    copy.classList.add("done");
    setTimeout(() => { copy.textContent = "Copy"; copy.classList.remove("done"); }, 1400);
    return;
  }
  const a = e.target.closest("a[href]");
  if (!a) return;
  const href = a.getAttribute("href");
  if (href.startsWith("#")) {
    e.preventDefault();
    scrollToHeading(safeDecode(href.slice(1)));
    return;
  }
  e.preventDefault();
  post({ type: "link", href: a.href, raw: href });
});

// ---------- Reading time ----------

const NOT_PROSE = ".meta, .code-block, .mermaid-block, .math, .doc-stats, .footnotes, button";
function showStats(root) {
  // Switched off in Settings: nothing to count. (Switching it on counts then; see setAppearance.)
  if (document.documentElement.classList.contains("no-stats") || root.querySelector(":scope > .doc-stats")) return;
  // Count words in place (no copy of the document), skipping code, diagrams, maths and footnotes.
  // Rejecting an element skips everything inside it, so code and diagrams cost nothing.
  const walker = document.createTreeWalker(root, NodeFilter.SHOW_ELEMENT | NodeFilter.SHOW_TEXT, {
    acceptNode: (n) => (n.nodeType === 1 && n.matches(NOT_PROSE) ? NodeFilter.FILTER_REJECT : NodeFilter.FILTER_ACCEPT),
  });
  const word = /[\p{L}\p{N}][\p{L}\p{N}'’_-]*/gu;
  let words = 0;
  while (walker.nextNode()) {
    if (walker.currentNode.nodeType === 3) words += (walker.currentNode.nodeValue.match(word) || []).length;
  }
  if (words < 30) return;
  const minutes = Math.max(1, Math.round(words / 230));
  const stats = document.createElement("div");
  stats.className = "doc-stats";
  stats.setAttribute("aria-label", `${minutes} minute read, ${words.toLocaleString()} words`);
  stats.textContent = `${minutes} min read · ${words.toLocaleString()} words`;
  root.prepend(stats);
}

// ---------- Progress bar ----------

const progressBar = document.createElement("div");
progressBar.id = "progress";
progressBar.setAttribute("aria-hidden", "true");
document.body.append(progressBar);

function updateProgress() {
  const max = document.documentElement.scrollHeight - innerHeight;
  progressBar.classList.toggle("hidden", max < 120);
  progressBar.style.transform = `scaleX(${max > 0 ? Math.min(1, Math.max(0, scrollY / max)) : 0})`;
}
window.addEventListener("resize", updateProgress, { passive: true });

// ---------- Collapsible sections ----------

// Folded heading ids per document, kept while the app runs (re-renders keep them).
let currentDoc = "";
const foldsByDoc = new Map();
const folds = () => {
  if (!foldsByDoc.has(currentDoc)) foldsByDoc.set(currentDoc, new Set());
  return foldsByDoc.get(currentDoc);
};
const headingLevel = (el) => (/^H[1-6]$/.test(el.tagName) ? Number(el.tagName[1]) : 0);

function addFoldButtons(fragment) {
  // Top-level headings only (:scope doesn't work on a DocumentFragment).
  for (const h of [...fragment.children].filter((el) => headingLevel(el))) {
    const b = document.createElement("button");
    b.type = "button";
    b.className = "fold";
    h.prepend(b);
  }
}

// Recompute what's hidden from the folded set, top to bottom.
function applyFolds(measure = true) {
  const set = folds();
  let hideBelow = 0;
  for (const el of article().children) {
    const level = headingLevel(el);
    if (level && hideBelow && level <= hideBelow) hideBelow = 0;
    el.classList.toggle("folded-away", hideBelow > 0);
    if (level) {
      const folded = set.has(el.id);
      const button = el.querySelector(":scope > button.fold");
      // Only the heading that changed (or a new one) needs its button described again.
      const changed = el.classList.contains("folded") !== folded || !button?.hasAttribute("aria-label");
      el.classList.toggle("folded", folded);
      if (button && changed) {
        const name = `${folded ? "Expand" : "Collapse"} “${headingText(el)}”`;
        button.setAttribute("aria-expanded", String(!folded));
        button.setAttribute("aria-label", name);
        button.title = name;
      }
      if (folded && !hideBelow) hideBelow = level;
    }
  }
  // What is on screen has changed: the page is shorter or longer, and the section that was
  // current may now be hidden.
  if (measure) { updateProgress(); updateActiveHeading(); }
}

// A heading's words without its fold button.
const headingText = (h) => [...h.childNodes].filter((n) => !(n.nodeType === 1 && n.matches("button")))
  .map((n) => n.textContent).join("").trim();

function toggleFold(h) {
  if (!h?.id) return;
  const set = folds();
  if (set.has(h.id)) set.delete(h.id); else set.add(h.id);
  applyFolds();
}

function setAllFolds(folded) {
  const set = folds();
  set.clear();
  if (folded) for (const h of article().children) if (headingLevel(h) > 1) set.add(h.id);
  applyFolds();
}

// Unfold whatever hides `node` (a search match, a heading someone jumped to).
function reveal(node) {
  let el = node;
  while (el && el.parentElement !== article()) el = el.parentElement;
  if (!el || !el.classList.contains("folded-away")) return;
  const set = folds();
  let min = headingLevel(el) || 7;
  for (let p = el.previousElementSibling; p; p = p.previousElementSibling) {
    const level = headingLevel(p);
    if (level && level < min) { set.delete(p.id); min = level; }
  }
  applyFolds();
}

// ---------- Image lightbox ----------

let lightbox = null;
let lightboxOpener = null;
function openLightbox(img) {
  closePeek();
  lightboxOpener = img;
  lightbox = document.createElement("div");
  lightbox.id = "lightbox";
  lightbox.setAttribute("role", "dialog");
  lightbox.setAttribute("aria-modal", "true");
  // (The picture itself carries the description; said here and in the caption too, VoiceOver
  // read it three times.)
  lightbox.setAttribute("aria-label", "Image viewer");
  lightbox.tabIndex = -1;
  const big = document.createElement("img");
  big.src = img.currentSrc || img.src;
  big.alt = img.alt;
  const close = document.createElement("button");
  close.type = "button";
  close.className = "lightbox-close";
  close.setAttribute("aria-label", "Close image");
  close.title = "Close (Esc)";
  lightbox.append(close, big);
  if (img.alt) {
    const caption = document.createElement("div");
    caption.className = "caption";
    caption.textContent = img.alt;
    caption.setAttribute("aria-hidden", "true");
    lightbox.append(caption);
  }
  document.body.append(lightbox);
  void lightbox.offsetWidth;  // start the fade from the initial style, without waiting for a frame
  lightbox.classList.add("open");
  lightbox.focus({ preventScroll: true });
  post({ type: "overlay", open: true });
}

// Click the picture to see it at full size (and scroll around); click outside it to close.
function lightboxClick(e) {
  if (e.target.tagName === "IMG") { lightbox.classList.toggle("actual"); return; }
  closeLightbox();
}

function closeLightbox() {
  if (!lightbox) return;
  const box = lightbox;
  lightbox = null;
  box.classList.remove("open");
  setTimeout(() => box.remove(), reducedMotion() ? 0 : 180);
  // Put the keyboard back where it was.
  if (lightboxOpener?.isConnected) lightboxOpener.focus({ preventScroll: true });
  lightboxOpener = null;
  post({ type: "overlay", open: false });
}

const viewable = (img) => img && img.classList.contains("zoomable") && img.closest("#content");

document.addEventListener("keydown", (e) => {
  if (e.key === "Escape" && (lightbox || peek.card)) { closeLightbox(); closePeek(); e.preventDefault(); return; }
  if (e.key !== "Enter" && e.key !== " ") return;
  if (lightbox) {
    // Return or Space in the viewer: actual size and back. Tab stays inside it.
    if (e.target.tagName !== "BUTTON") { lightbox.classList.toggle("actual"); e.preventDefault(); }
  } else if (e.target.tagName === "IMG" && viewable(e.target)) {
    openLightbox(e.target);
    e.preventDefault();
  }
});
document.addEventListener("keydown", (e) => {
  if (e.key === "Tab" && lightbox) { e.preventDefault(); lightbox.querySelector("button").focus(); }
});

// Pictures worth a closer look can be reached with Tab and opened with Return. Icons and badges
// can't: a page of them would be a page of Tab stops. They stay images to VoiceOver, with a hint.
function markZoomable(img) {
  if (!img.complete || !img.naturalWidth) return;
  // Photo-sized, or a banner or timeline: wide and short, but with plenty in it. Badges, icons
  // and hairlines are neither.
  const w = img.naturalWidth, h = img.naturalHeight;
  const big = (w >= 160 && h >= 100) || (w * h >= 30000 && Math.min(w, h) >= 40);
  const worth = big && !img.closest("a") && !img.classList.contains("remote-blocked");
  img.classList.toggle("zoomable", worth);
  if (worth) {
    img.tabIndex = 0;
    img.setAttribute("aria-description", matchMedia("(hover: none)").matches ? "Opens larger" : "Press Return to view larger");
    // A Tab stop needs a name; a picture with no description would be announced as nothing.
    if (!img.alt.trim() && !img.hasAttribute("aria-label")) { img.setAttribute("aria-label", "Image"); img.dataset.named = ""; }
  } else {
    img.removeAttribute("tabindex");
    img.removeAttribute("aria-description");
    if ("named" in img.dataset) { img.removeAttribute("aria-label"); delete img.dataset.named; }
  }
}
document.addEventListener("load", (e) => {
  if (e.target.tagName === "IMG" && e.target.closest("#content")) markZoomable(e.target);
}, true);

// ---------- Link previews ----------

// Hover a link to another Markdown file for a moment and the app sends its text back (showPeek).
const peek = { timer: null, hideTimer: null, link: null, card: null, href: null, raw: null, seq: 0 };
const isMarkdownLink = (a) => {
  try {
    const u = new URL(a.href);
    return u.protocol === "hashtag-file:" && /\.(md|markdown|mdown|mkd|mkdn|mdx|mdwn)$/i.test(u.pathname);
  } catch { return false; }
};

// Same file with no #section: there is nothing new to show.
const worthPeeking = (a) => {
  if (!aids.previews || !isMarkdownLink(a)) return false;
  const u = new URL(a.href);
  return u.hash.length > 1 || safeDecode(u.pathname) !== currentDoc;
};

function askForPeek(a, delay) {
  clearTimeout(peek.timer);
  peek.timer = setTimeout(() => {
    peek.link = a;
    peek.href = a.href;
    peek.raw = a.getAttribute("href");
    post({ type: "peek", href: a.href, id: ++peek.seq });
  }, delay);
}

function leavePeek() {
  clearTimeout(peek.timer);
  clearTimeout(peek.hideTimer);
  // A request still waiting when this fires was made after leaving (for the next link), so the
  // hide closes the old card and leaves that request alone.
  peek.hideTimer = setTimeout(() => closePeek(false, true), 250);
}

document.addEventListener("mouseover", (e) => {
  if (e.target.closest("body > .peek")) { clearTimeout(peek.hideTimer); return; }
  const a = e.target.closest("#content a[href]");
  // Back on the link whose preview is showing: it stays.
  if (a && a === peek.link) { clearTimeout(peek.hideTimer); return; }
  if (!a || !worthPeeking(a)) return;
  askForPeek(a, 450);
});

document.addEventListener("mouseout", (e) => {
  const from = e.target.closest("#content a[href], body > .peek");
  if (!from) return;
  if (e.relatedTarget && (from.contains(e.relatedTarget) || e.relatedTarget.closest?.("body > .peek"))) return;
  leavePeek();
});

// The same preview when a link is reached with Tab.
document.addEventListener("focusin", (e) => {
  const a = e.target.closest?.("#content a[href]");
  if (a && a === peek.link) { clearTimeout(peek.hideTimer); return; }
  if (a && a.matches(":focus-visible") && worthPeeking(a)) askForPeek(a, 600);
});
document.addEventListener("focusout", (e) => {
  if (e.target.closest?.("#content a[href]")) leavePeek();
});

// Heading ids are always lower case, so no heading can be given this one.
const PEEK_TITLE = "HashtagPeekTitle";

function showPeek({ id, title, markdown, baseURL, missing }) {
  if (id !== peek.seq || !peek.link || lightbox) return;
  // The page was re-rendered while the app read the file: the link is gone.
  if (!peek.link.isConnected) { closePeek(); return; }
  closePeek(true);
  const card = document.createElement("div");
  card.id = "peek";
  card.className = "peek";
  card.setAttribute("role", "tooltip");
  const head = document.createElement("div");
  head.className = "peek-title";
  head.id = PEEK_TITLE;
  head.textContent = title;
  // VoiceOver hears where the link leads, not the whole preview.
  peek.link.setAttribute("aria-describedby", PEEK_TITLE);
  card.append(head);
  const body = document.createElement("div");
  body.className = "peek-body markdown";
  if (missing) {
    body.classList.add("peek-missing");
    body.textContent = "This file doesn’t exist.";
  } else if (!markdown.trim()) {
    body.classList.add("peek-missing");
    body.textContent = "This file is empty.";
  } else {
    const template = document.createElement("template");
    template.innerHTML = mdPeek.render(markdown);
    sanitize(template.content, currentRemoteImages);
    // Relative images in the peeked file resolve against its own folder.
    for (const img of template.content.querySelectorAll("img[src]")) {
      try { img.src = new URL(img.getAttribute("src"), baseURL).href; } catch { img.remove(); }
    }
    template.content.querySelectorAll("a").forEach((a) => a.replaceWith(...a.childNodes));
    applyCached(template.content);
    body.append(template.content);
  }
  card.append(body);
  document.body.append(card);
  placePeek(card, peek.link);
  peek.card = card;
  void card.offsetWidth;
  card.classList.add("open");
  // Maths in the preview is typeset as on the page (diagrams stay as their source: a card is too
  // small for them). The card may have gone by the time KaTeX has loaded.
  const maths = body.querySelectorAll(".math:not(.done)");
  if (maths.length) {
    loadKaTeX().then(() => {
      if (peek.card !== card) return;
      typeset(maths);
      card.classList.remove("above");
      placePeek(card, peek.link);
    }, () => {});
  }
  // Esc closes the preview before anything else in the window.
  post({ type: "overlay", open: true });
}

function placePeek(card, link) {
  const r = link.getBoundingClientRect();
  const w = Math.min(380, innerWidth - 24);
  card.style.width = `${w}px`;
  const left = Math.min(Math.max(12, r.left), innerWidth - w - 12);
  card.style.left = `${left + scrollX}px`;
  const below = innerHeight - r.bottom;
  if (below >= 220 || below >= r.top) card.style.top = `${r.bottom + scrollY + 8}px`;
  else { card.style.top = `${r.top + scrollY - 8}px`; card.classList.add("above"); }
}

function closePeek(keepLink = false, keepRequest = false) {
  if (!keepRequest) clearTimeout(peek.timer);
  if (peek.card) {
    const card = peek.card;
    card.classList.remove("open");
    // The ids go (a new card may need them); the class keeps it styled while it fades.
    card.removeAttribute("id");
    card.querySelector(`#${PEEK_TITLE}`)?.removeAttribute("id");
    setTimeout(() => card.remove(), reducedMotion() ? 0 : 150);
    document.querySelectorAll(`[aria-describedby="${PEEK_TITLE}"]`).forEach((a) => a.removeAttribute("aria-describedby"));
    if (!lightbox) post({ type: "overlay", open: false });
  }
  peek.card = null;
  if (!keepLink) peek.link = null;
}

// The article as it reads, without the app's own controls and with every folded section open.
function cleanArticle() {
  const copy = article().cloneNode(true);
  copy.querySelectorAll("button, .doc-stats").forEach((n) => n.remove());
  copy.querySelectorAll(".folded-away, .folded").forEach((n) => n.classList.remove("folded-away", "folded"));
  copy.querySelectorAll("[tabindex], .zoomable").forEach((n) => {
    n.removeAttribute("tabindex"); n.removeAttribute("aria-description"); n.classList.remove("zoomable");
    if ("named" in n.dataset) { n.removeAttribute("aria-label"); delete n.dataset.named; }
  });
  // A picture that failed to load here still has its address, and may load where the copy is
  // read: it goes out as the document wrote it, without this moment's placeholder.
  copy.querySelectorAll("img[data-unloaded][src]").forEach((img) => {
    img.classList.remove("remote-blocked");
    if ("noalt" in img.dataset) img.alt = "";
    if (img.dataset.unloaded) img.title = img.dataset.unloaded; else img.removeAttribute("title");
    delete img.dataset.noalt; delete img.dataset.unloaded;
  });
  copy.querySelectorAll("[class='']").forEach((n) => n.removeAttribute("class"));
  return copy;
}

// Pictures on this Mac are marked for the app, which reads them and puts them into the exported
// file itself (Renderer.embedPictures), so the file shows them wherever it goes. (The page can't
// read them itself: it may not fetch anything.) The mark carries a token the app made up for this
// export, which no document can know, so text that merely looks like a mark is left alone; and
// the address as written, which the app puts back for a picture it can't include.
function markLocalPictures(root, token) {
  if (!/^[0-9a-z]+$/i.test(token || "")) return;
  for (const img of root.querySelectorAll("img[src]")) {
    const raw = img.getAttribute("src");
    if (loadKind(raw) !== "local") continue;
    let url;
    try { url = new URL(raw, document.baseURI); } catch { continue; }
    if (url.protocol !== "hashtag-file:") continue;
    img.setAttribute("src", `hashtag-embed:${token}:${encodeURIComponent(url.href)}:${encodeURIComponent(raw)}`);
    img.removeAttribute("srcset");
  }
}

// Standalone HTML for export: the rendered article plus the page's own styles inlined.
function exportHTML(title, token) {
  const css = [...document.styleSheets].map((sheet) => {
    try { return [...sheet.cssRules].map((r) => r.cssText).join("\n"); } catch { return ""; }
  }).join("\n").replace(/url\((['"]?)hashtag-app:\/\/\/web\/katex\//g,
    // KATEX_VERSION is filled in by the build from the installed package.
    `url($1https://cdn.jsdelivr.net/npm/katex@${KATEX_VERSION}/dist/`);
  const root = document.documentElement;
  // (Marked in a copy that belongs to no page, so a picture's new address isn't loaded.)
  const article = document.implementation.createHTMLDocument("").importNode(cleanArticle(), true);
  markLocalPictures(article, token);
  return `<!DOCTYPE html>
<html lang="en" data-theme="${currentTheme()}" data-width="${escapeHTML(root.dataset.width || "medium")}" data-font="${escapeHTML(root.dataset.font || "sans")}" style="--font-size:${escapeHTML(getComputedStyle(root).getPropertyValue("--font-size"))}">
<head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; img-src * data:; media-src *; font-src https://cdn.jsdelivr.net data:">
<title>${escapeHTML(title || "Document")}</title>
<style>${css}</style></head>
<body><main id="content" class="markdown">${article.innerHTML}</main></body></html>`;
}

// What a copy may carry to another app: structure and words. Anything else is unwrapped (its text
// kept) or, for the tags in DROP, left out. No styles, classes, pictures or local addresses, so
// nothing hidden in the document travels with a paste.
const COPY_TAGS = new Set(["p", "br", "hr", "h1", "h2", "h3", "h4", "h5", "h6", "strong", "b", "em", "i", "u", "s",
  "del", "ins", "mark", "sub", "sup", "code", "pre", "kbd", "blockquote", "ul", "ol", "li", "dl", "dt", "dd",
  "table", "thead", "tbody", "tfoot", "tr", "th", "td", "a", "abbr", "cite", "q", "small"]);
const COPY_DROP = new Set(["script", "style", "svg", "math", "button", "template", "noscript", "select", "textarea",
  "audio", "video", "canvas", "iframe", "object", "embed", "picture", "source",
  // Tags the browser never shows.
  "dialog", "datalist", "rp", "title", "noembed", "noframes", "optgroup", "option"]);
const COPY_BLOCKS = new Set(["div", "section", "article", "details", "summary", "figure", "figcaption", "header", "footer", "main", "aside", "nav"]);
// What the browser itself does not show. Copy As goes no further than this: whether styled text
// can be read (its colour, its size, where it sits) is not something to guess at.
const HIDDEN = /display\s*:\s*none|visibility\s*:\s*(?:hidden|collapse)|font-size\s*:\s*0(?![.\d])|opacity\s*:\s*0(?![.\d]*[1-9])/i;

// A link worth pasting into another app or sending to someone: mail, or a web address on a
// public host. Addresses on this Mac or this network (localhost, 192.168…, printer.local, a bare
// machine name) say something about the writer's set-up and lead nowhere for anyone else. The
// URL parser has already turned forms such as 0x7f.1 or 2130706433 into dotted numbers.
function meansSomethingElsewhere(href) {
  const url = absoluteURL(href);
  if (!url) return false;
  if (url.protocol === "mailto:") return true;
  if (url.protocol !== "http:" && url.protocol !== "https:") return false;
  const host = url.hostname.toLowerCase().replace(/\.$/, "");
  // No dot: a bare machine name, or an IPv6 address written out.
  if (!host.includes(".") || /\.(local|localhost|internal|lan|home|home\.arpa)$/.test(host)) return false;
  const ip = /^(\d+)\.(\d+)\.(\d+)\.(\d+)$/.exec(host)?.slice(1).map(Number);
  if (ip) {
    const [a, b] = ip;
    if (a === 0 || a === 10 || a === 127 || a >= 224 || (a === 169 && b === 254) || (a === 172 && b >= 16 && b <= 31)
      || (a === 192 && b === 168) || (a === 100 && b >= 64 && b <= 127)) return false;
  }
  return true;
}

function copyNode(node, out) {
  if (node.nodeType === 3) { out.append(node.data); return; }
  if (node.nodeType !== 1) return;
  const tag = node.localName;
  if (COPY_DROP.has(tag) || node.hidden || HIDDEN.test(node.getAttribute("style") || "")
    || node.matches(".code-bar, .katex-mathml, .mermaid-src, .meta, .doc-stats, .footnote-backref")) return;
  // Maths goes as the TeX it was written in; a diagram as its source.
  if (node.matches(".math")) {
    const tex = node.dataset.tex ?? node.textContent;
    out.append(node.classList.contains("math-display") ? `$$${tex}$$` : `$${tex}$`);
    return;
  }
  if (node.matches(".mermaid-block")) {
    const pre = document.createElement("pre");
    pre.append(Object.assign(document.createElement("code"), { textContent: node.dataset.src ?? node.textContent }));
    out.append(pre);
    return;
  }
  // A picture is its description; one with none still leaves a sign that it was there.
  if (tag === "img") { out.append(("noalt" in node.dataset ? "" : node.alt.trim()) || "[Image]"); return; }
  // The title of a note or warning is told apart by its style alone, which a copy doesn't carry.
  if (node.matches(".markdown-alert-title")) {
    const title = node.textContent.trim();
    const p = document.createElement("p");
    p.append(Object.assign(document.createElement("strong"), { textContent: title.charAt(0).toUpperCase() + title.slice(1) }));
    out.append(p);
    return;
  }
  if (tag === "input") { if (node.type === "checkbox") out.append(node.checked ? "☑ " : "☐ "); return; }
  let target = out;
  if (COPY_TAGS.has(tag)) {
    target = document.createElement(tag);
    if (tag === "a") {
      // Only addresses that mean something outside this Mac.
      const href = (node.getAttribute("href") || "").trim();
      if (meansSomethingElsewhere(href)) target.setAttribute("href", href);
      else target = document.createElement("span");
    }
    for (const attr of ["colspan", "rowspan", "start"]) {
      if (/^\d{1,4}$/.test(node.getAttribute(attr) || "")) target.setAttribute(attr, node.getAttribute(attr));
    }
    out.append(target);
  } else if (COPY_BLOCKS.has(tag) && node.childNodes.length) {
    target = document.createElement("div");
    out.append(target);
  }
  for (const child of node.childNodes) copyNode(child, target);
}

// What a selection holds, with the shape it had. A range that lies inside one code block, list
// or table comes back as loose text, items or cells; put back inside empty copies of what
// surrounded it, several code lines stay several lines and part of a list is still a list.
// Words picked out of a paragraph get no wrapping: they are just words.
function selectedContents(range) {
  let contents = range.cloneContents();
  let inside = range.commonAncestorContainer;
  if (inside.nodeType !== 1) inside = inside.parentElement;
  const el = article();
  const pre = inside.closest("pre");
  let outermost = null;
  if (pre && el.contains(pre)) outermost = pre;
  else if (/^(ul|ol|table|thead|tbody|tfoot|tr)$/.test(inside.localName)) outermost = inside.closest("ul, ol, table");
  if (!outermost || !el.contains(outermost)) return contents;
  for (let around = inside; around; around = around.parentElement) {
    if (/^(pre|code|ul|ol|table|thead|tbody|tfoot|tr)$/.test(around.localName)) {
      const shell = around.cloneNode(false);
      shell.append(contents);
      contents = document.createDocumentFragment();
      contents.append(shell);
    }
    if (around === outermost) break;
  }
  return contents;
}

// For Copy as Rich Text / Plain Text. In the reader: the selection if there is one, else the whole
// document. With `source` (Markdown from the editor): that text, rendered aside without touching
// the page. Returns simple HTML (other apps apply their own styles) and the text as it reads.
function copyPayload(source) {
  const selection = getSelection();
  let from;
  let selected = false;
  if (typeof source === "string") {
    const template = document.createElement("template");
    template.innerHTML = mdPeek.render(source);
    sanitize(template.content, false);
    from = template.content;
  } else {
    const el = article();
    if (selection.rangeCount && !selection.isCollapsed && el.contains(selection.anchorNode)) {
      selected = true;
      from = selectedContents(selection.getRangeAt(0));
    } else {
      from = cleanArticle();
    }
  }
  const holder = document.createElement("div");
  for (const child of from.childNodes) copyNode(child, holder);
  holder.querySelectorAll("span").forEach((n) => n.replaceWith(...n.childNodes));
  // innerText needs the nodes in the page to lay them out.
  holder.style.cssText = "position:fixed;left:-99999px;top:0;width:700px;white-space:normal";
  document.body.append(holder);
  const text = holder.innerText.replace(/\n{3,}/g, "\n\n").trim();
  holder.removeAttribute("style");
  const html = holder.innerHTML;
  holder.remove();
  return { html, text, selected };
}

// Copy As → Markdown from the page: the source of what is selected. Words picked out of one
// block, written there just as they read, are copied as they are; otherwise the whole of every
// block the selection reaches into (from the line the first begins on to the line the next block
// after the selection begins on). Null when nothing in the document is selected.
function selectionMarkdown() {
  const selection = getSelection();
  const el = article();
  if (lastMarkdown === null || !selection.rangeCount || selection.isCollapsed || !el.contains(selection.anchorNode)) return null;
  const range = selection.getRangeAt(0);
  // Footnotes are shown at the end but written where they were defined, so their line numbers
  // are out of the page's order: they count only for a selection that starts among them.
  const elementOf = (node) => (node.nodeType === 1 ? node : node.parentElement);
  const inNotes = !!elementOf(range.startContainer)?.closest(".footnotes");
  const blocks = [...el.querySelectorAll("[data-line]")].filter((b) => !!b.closest(".footnotes") === inNotes);
  const startsBefore = (block, node, offset) => {
    const at = document.createRange();
    at.setStart(node, offset);
    return at.compareBoundaryPoints(Range.START_TO_START, rangeAt(block)) >= 0;
  };
  // Whether the selection takes in anything of a block it ends in: a triple-clicked paragraph
  // ends at the very start of the next block, which it hasn't selected.
  const reaches = (block) => {
    const part = document.createRange();
    part.setStartBefore(block);
    part.setEnd(range.endContainer, range.endOffset);
    const taken = part.cloneContents();
    return taken.textContent.trim() !== "" || !!taken.querySelector("img, svg, hr, input, video, audio");
  };
  let first = null, next = null, last = null;
  for (const block of blocks) {
    if (startsBefore(block, range.startContainer, range.startOffset)) { first = last = block; continue; }
    if (startsBefore(block, range.endContainer, range.endOffset) && reaches(block)) { last = block; continue; }
    // The first block after the selection, as long as it is written after where it starts.
    if (Number(block.dataset.line) > (first ? Number(first.dataset.line) : -1)) { next = block; break; }
  }
  const lines = lastMarkdown.split("\n");
  const from = first ? Number(first.dataset.line) : 0;
  // Footnotes written after the last block selected (usually all of them, at the bottom of the
  // file) end the copy too, though they aren't among the blocks above.
  const lastLine = last ? Number(last.dataset.line) : -1;
  const notesAfter = inNotes ? [] : [...el.querySelectorAll(".footnotes [data-line]")]
    .map((b) => Number(b.dataset.line)).filter((line) => line > lastLine);
  const to = Math.min(next ? Number(next.dataset.line) : lines.length, ...notesAfter);
  const source = lines.slice(from, Math.max(to, from + 1)).join("\n").replace(/\s+$/, "");
  // Inside one block: the selected words themselves, when the source has them just once.
  const words = selection.toString().trim();
  const innermost = first && blocks.filter((b) => b.contains(range.commonAncestorContainer)).pop();
  if (words && innermost === first && source.split(words).length === 2) return words;
  return source;
}
const rangeAt = (node) => { const r = document.createRange(); r.setStartBefore(node); return r; };

window.hashtag = {
  render,
  setAppearance,
  scrollToHeading: (id) => scrollToHeading(id),
  scrollToLine,
  search: (q, fromLine = -1) => runSearch(q, true, fromLine),
  searchNext: () => step(1),
  searchPrev: () => step(-1),
  clearSearch: () => runSearch("", false),
  exportHTML,
  copyPayload,
  selectionMarkdown,
  showPeek,
  closeOverlay: () => { closeLightbox(); closePeek(); },
  setAllFolds,
  get markdown() { return lastMarkdown; },
  // For the tests, which run these in the real page: raw HTML through the sanitiser.
  clean: (html, remoteImages = true) => {
    const template = document.createElement("template");
    template.innerHTML = html;
    sanitize(template.content, remoteImages);
    return template.innerHTML;
  },
};

post({ type: "ready" });

// Builds the renderer into the app bundle's Resources/web folder.
import { build } from "esbuild";
import { cpSync, mkdirSync, rmSync, readFileSync as read } from "node:fs";

const out = "../Hashtag/Resources/web";
rmSync(out, { recursive: true, force: true });
mkdirSync(`${out}/katex`, { recursive: true });

// Exported HTML fetches KaTeX's fonts from a CDN; the address must name the version that is bundled.
const katexVersion = JSON.parse(read("node_modules/katex/package.json", "utf8")).version;
const common = { bundle: true, minify: true, format: "iife", target: "safari18", legalComments: "none", metafile: true,
  define: { KATEX_VERSION: JSON.stringify(katexVersion) } };
// Every file esbuild put in a bundle, so the licence list below is what ships, not what's installed.
const bundledFiles = new Set();
const bundle = async (options) => {
  const result = await build({ ...common, ...options });
  for (const input of Object.keys(result.metafile.inputs)) bundledFiles.add(input);
};
await bundle({ entryPoints: ["src/reader.js"], outfile: `${out}/reader.js` });
await bundle({ entryPoints: ["src/highlight.js"], outfile: `${out}/highlight.js` });
await bundle({ entryPoints: ["src/highlight-all.js"], outfile: `${out}/highlight-all.js` });
await build({ entryPoints: ["src/reader.css"], outfile: `${out}/reader.css`, minify: true, bundle: true });

cpSync("src/reader.html", `${out}/reader.html`);
cpSync("node_modules/mermaid/dist/mermaid.min.js", `${out}/mermaid.min.js`);
cpSync("node_modules/katex/dist/katex.min.js", `${out}/katex/katex.min.js`);
cpSync("node_modules/katex/dist/katex.min.css", `${out}/katex/katex.min.css`);
mkdirSync(`${out}/katex/fonts`);
// woff2 only: every WebKit we target supports it, and it keeps the bundle small.
for (const f of (await import("node:fs")).readdirSync("node_modules/katex/dist/fonts")) {
  if (f.endsWith(".woff2")) cpSync(`node_modules/katex/dist/fonts/${f}`, `${out}/katex/fonts/${f}`);
}
// Quick Look extension: the renderer as one function for a JSContext, plus the same stylesheet.
const ql = "../HashtagQuickLook/Resources";
mkdirSync(ql, { recursive: true });
await bundle({ entryPoints: ["src/quicklook.js"], outfile: `${ql}/quicklook.js` });
cpSync(`${out}/reader.css`, `${ql}/reader.css`);
// Documents shown inside the app (Help menu, About): the guide, changelog, licence and the full
// licence texts of everything bundled, so the notices ship with the app.
const { readdirSync, readFileSync, writeFileSync, existsSync } = await import("node:fs");
mkdirSync(`${out}/docs`);
for (const [from, to] of [["../docs/Guide.md", "Hashtag Guide.md"], ["../CHANGELOG.md", "Release Notes.md"],
  ["../LICENSE", "Licence.md"], ["../ACKNOWLEDGEMENTS.md", "Acknowledgements.md"]]) {
  if (existsSync(from)) cpSync(from, `${out}/docs/${to}`);
}
// A small folder of notes to explore (Help → Sample Folder, and the Welcome screen). Its links to
// the guide (`../Hashtag%20Guide.md`) name the guide as it is here, beside it in docs/, so they work
// in the app (and Link Check passes) but not when browsing docs/Sample Folder on GitHub. Keep it so.
if (existsSync("../docs/Sample Folder")) cpSync("../docs/Sample Folder", `${out}/docs/Sample Folder`, { recursive: true });
// What ships: packages esbuild bundled, KaTeX (copied whole), and Mermaid with everything its
// pre-built file contains (its dependencies, and theirs). Type-only packages hold no code.
const roots = new Map();   // package folder → why it's here
for (const file of bundledFiles) {
  const at = file.lastIndexOf("node_modules/");
  if (at < 0) continue;
  const parts = file.slice(at + 13).split("/");
  roots.set(file.slice(0, at + 13) + (parts[0].startsWith("@") ? `${parts[0]}/${parts[1]}` : parts[0]), "");
}
roots.set("node_modules/katex", "");
// Ours: bundled by esbuild or copied whole, at the installed version.
const ours = new Set(roots.keys());
// Installed alongside Mermaid's dependencies but only used by their command-line tools or in Node.
const notShipped = new Set(["commander", "iconv-lite", "safer-buffer", "rw", "@antfu/install-pkg",
  "package-manager-detector", "tinyexec", "import-meta-resolve"]);
// A dependency is looked for the way Node does: nearest node_modules first.
const resolve = (name, from) => {
  for (let dir = from; ; dir = dir.slice(0, dir.lastIndexOf("/node_modules/"))) {
    if (existsSync(`${dir}/node_modules/${name}/package.json`)) return `${dir}/node_modules/${name}`;
    if (!dir.includes("/node_modules/")) break;
  }
  return existsSync(`node_modules/${name}/package.json`) ? `node_modules/${name}` : null;
};
const queue = ["node_modules/mermaid"];
while (queue.length) {
  const root = queue.pop();
  if (roots.get(root) === "mermaid") continue;
  roots.set(root, "mermaid");
  const pkg = JSON.parse(readFileSync(`${root}/package.json`, "utf8"));
  for (const name of Object.keys(pkg.dependencies ?? {})) {
    if (name.startsWith("@types/")) continue;
    const found = notShipped.has(name) ? null : resolve(name, root);
    if (found) queue.push(found);
  }
}
// LICENSE, LICENCE.md, LICENSE-MIT.txt, COPYING, NOTICE: a licence text, not a script that
// happens to be named for one (cytoscape has a license-update.mjs).
const licenceFile = /^(un)?(licen[sc]e|copying|notice)(-[a-z0-9]+)?(\.(md|txt|markdown))?$/i;
const packages = [];
for (const root of roots.keys()) {
  const pkg = JSON.parse(readFileSync(`${root}/package.json`, "utf8"));
  const files = readdirSync(root).filter((f) => licenceFile.test(f)).sort();
  const text = files.length ? files.map((f) => readFileSync(`${root}/${f}`, "utf8").trim()).join("\n\n")
    : "No licence file in the package; see its repository.";
  // A package that doesn't name its licence but ships the MIT text is MIT (khroma).
  const named = typeof pkg.license === "string" ? pkg.license : pkg.license?.type;
  const license = named ?? (/Permission is hereby granted, free of charge/.test(text) && /MIT License/i.test(text) ? "MIT" : "see text");
  packages.push({ name: pkg.name, version: pkg.version, ours: ours.has(root), license, text });
}
// Kept by hand: things that ship without a package of their own (web/licences/*.txt, first line = title).
const extras = existsSync("licences") ? readdirSync("licences").filter((f) => f.endsWith(".txt")).sort().map((f) => {
  const [title, ...rest] = readFileSync(`licences/${f}`, "utf8").split("\n");
  return { title: title.trim(), text: rest.join("\n").trim() };
}) : [];
// Mermaid's file was built by its authors, from the versions they had; its source maps (and its
// parser's) say which. Those are the versions that ship, so the table shows them. The licence text
// still comes from the installed copy of the same package.
const embedded = new Map();   // name → versions inside Mermaid's file
const parserMaps = "node_modules/@mermaid-js/parser/dist";
const maps = ["node_modules/mermaid/dist/mermaid.min.js.map",
  ...(existsSync(parserMaps) ? readdirSync(parserMaps, { recursive: true }).map((f) => `${parserMaps}/${f}`)
    .filter((f) => f.endsWith(".map") && f.includes("core")) : [])];
for (const file of maps.filter((f) => existsSync(f))) {
  for (const source of JSON.parse(readFileSync(file, "utf8")).sources ?? []) {
    const found = /node_modules\/\.pnpm\/((?:@[^/+]+\+)?[^/@]+)@([^/_(]+)/.exec(source);
    if (!found) continue;
    const name = found[1].replace("+", "/");
    embedded.set(name, (embedded.get(name) ?? new Set()).add(found[2]));
  }
}
// Versions in number order ("9.0.0" before "10.0.0"), the same on every machine.
const byVersion = (a, b) => {
  const x = a.split(/[.+-]/), y = b.split(/[.+-]/);
  for (let i = 0; i < Math.max(x.length, y.length); i++) {
    const m = x[i] ?? "", n = y[i] ?? "";
    if (m === n) continue;
    if (/^\d+$/.test(m) && /^\d+$/.test(n)) return Number(m) - Number(n);
    return m < n ? -1 : 1;
  }
  return 0;
};
for (const [name, inMermaid] of embedded) {
  const listed = packages.filter((p) => p.name === name);
  if (!listed.length) continue;
  const unmatched = [...inMermaid].filter((v) => !listed.some((p) => p.version === v)).sort(byVersion);
  // Copies that only Mermaid's dependencies brought in stand for what is inside Mermaid.
  const standIns = listed.filter((p) => !p.ours && !inMermaid.has(p.version)).sort((a, b) => byVersion(a.version, b.version));
  for (const version of unmatched) {
    const standIn = standIns.shift();
    if (standIn) standIn.version = version;
    // Ours at one version and Mermaid's at another: both ship.
    else packages.push({ ...listed[0], version, ours: false });
  }
}
// Named in a source map but with no notice here: a new Mermaid has brought something new.
const notes = extras.map((e) => e.title.toLowerCase()).join("\n");
const unlisted = [...embedded.keys()].filter((name) => !packages.some((p) => p.name === name) && !notes.includes(name.toLowerCase()));
if (unlisted.length) console.warn("in Mermaid but not in the licence list (add to web/licences):", unlisted.join(", "));
// Plain code-point order, so the page is the same whatever the build machine's language.
const byName = (a, b) => (a.name < b.name ? -1 : a.name > b.name ? 1 : byVersion(a.version, b.version));
packages.sort(byName);
const seen = new Set();
const unique = packages.filter((p) => !seen.has(`${p.name}@${p.version}`) && seen.add(`${p.name}@${p.version}`));
const fence = "~~~~";
const block = (text) => `${fence}\n${text.replaceAll(fence, "~ ~ ~ ~")}\n${fence}\n`;
writeFileSync(`${out}/docs/Third-Party Licences.md`,
  `# Third-party licences\n\nHashtag ships code from these ${unique.length} open-source packages ` +
  `(most of them as parts of Mermaid, at the versions Mermaid was built with). Their licence texts follow.\n\n| Package | Version | Licence |\n| --- | --- | --- |\n` +
  unique.map((p) => `| ${p.name} | ${p.version} | ${p.license} |`).join("\n") + "\n\n" +
  extras.map((e) => `## ${e.title}\n\n${block(e.text)}`).join("\n") + (extras.length ? "\n" : "") +
  unique.map((p) => `## ${p.name} ${p.version}\n\n${block(p.text)}`).join("\n"));
const missing = unique.filter((p) => p.text.startsWith("No licence file"));
if (missing.length) console.warn("no licence file:", missing.map((p) => p.name).join(", "));
console.log("built →", out, `(${unique.length} licences)`);

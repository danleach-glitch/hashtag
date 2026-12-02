// Shared by the app's renderer and the Quick Look extension.
import * as yaml from "js-yaml";

export const escapeHTML = (s) => s.replace(/[&<>"']/g, (c) => ({
  "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;",
}[c]));

// ---------- Front matter ----------

const formatDate = (d) => d.toLocaleDateString(undefined, { year: "numeric", month: "long", day: "numeric", timeZone: "UTC" });
// Front matter is shown, not trusted: YAML aliases let a few hundred bytes stand for hundreds of
// megabytes once written out. So there are two limits. `left` caps the characters one value may
// show. `steps` caps the work for the whole document: every value visited costs one step, whatever
// it holds (an empty string too), so the walk ends after a fixed number of steps.
const VALUE_LIMIT = 2000, MAX_DEPTH = 4, MAX_ENTRIES = 60, MAX_STEPS = 5000;
function formatValue(v, budget, depth = 0) {
  budget.steps.left -= 1;
  if (budget.left <= 0 || budget.steps.left < 0) return "";
  const take = (text) => {
    const out = text.length > budget.left ? `${text.slice(0, budget.left)}…` : text;
    budget.left -= Math.max(text.length, 1);
    return out;
  };
  if (v instanceof Date) return take(formatDate(v));
  if (typeof v === "string") {
    if (/^\d{4}-\d{2}-\d{2}$/.test(v)) {
      const d = new Date(`${v}T00:00:00Z`);
      if (!Number.isNaN(d.getTime())) return take(formatDate(d));
    }
    return take(v);
  }
  if (v && typeof v === "object") {
    if (depth >= MAX_DEPTH) return take("…");
    const list = Array.isArray(v);
    const parts = [];
    for (const [k, item] of list ? v.entries() : Object.entries(v)) {
      if (budget.left <= 0 || budget.steps.left <= 0) { parts.push("…"); break; }
      const text = formatValue(item, budget, depth + 1);
      parts.push(list ? text : `${take(String(k))}: ${text}`);
      budget.left -= 2;   // the separator
    }
    return list ? parts.join(", ") : `{${parts.join(", ")}}`;
  }
  return take(String(v));
}

// created_at, lastUpdated → "Created at", "Last updated"
const labelFor = (key) => {
  const words = String(key).replace(/([a-z])([A-Z])/g, "$1 $2").replace(/[_-]+/g, " ").trim().toLowerCase();
  return words.charAt(0).toUpperCase() + words.slice(1);
};

export function renderFrontMatter(raw) {
  if (!raw || !raw.trim()) return "";
  let data;
  try { data = raw.length > 100_000 ? null : yaml.load(raw); } catch {
    return `<section class="meta meta-raw"><pre>${escapeHTML(raw)}</pre></section>`;
  }
  if (!data || typeof data !== "object") return "";
  const { title, description, tags, ...rest } = data;
  // One allowance of work for the whole card, shared by every value in it.
  const steps = { left: MAX_STEPS };
  const show = (v, limit = VALUE_LIMIT) => formatValue(v, { left: limit, steps });
  const tagList = (Array.isArray(tags) ? tags : typeof tags === "string" ? tags.split(/[,\s]+/).filter(Boolean) : [])
    .slice(0, MAX_ENTRIES).map((t) => show(t, 80));
  let html = `<section class="meta">`;
  if (title) html += `<div class="meta-title">${escapeHTML(show(title, 300))}</div>`;
  if (description) html += `<div class="meta-desc">${escapeHTML(show(description, 1000))}</div>`;
  if (tagList.length) {
    html += `<div class="meta-tags">${tagList.map((t) => `<span class="tag">#${escapeHTML(t)}</span>`).join("")}</div>`;
  }
  const entries = Object.entries(rest).slice(0, MAX_ENTRIES);
  if (entries.length) {
    html += `<dl class="meta-fields">${entries.map(([k, v]) =>
      `<div><dt>${escapeHTML(labelFor(k).slice(0, 80))}</dt><dd>${escapeHTML(show(v))}</dd></div>`).join("")}</dl>`;
  }
  return html + `</section>`;
}


// Shared by the common and full highlight.js bundles.
const aliases = { sh: "bash", zsh: "bash", shell: "bash", console: "bash", yml: "yaml", js: "javascript",
  ts: "typescript", tsx: "typescript", jsx: "javascript", py: "python", rb: "ruby", rs: "rust",
  kt: "kotlin", md: "markdown", objc: "objectivec", "c++": "cpp", "c#": "csharp", ps1: "powershell" };

// Returns "done", "none" (no language given) or "missing" (not in this bundle).
export function install(hljs, name) {
  window[name] = (el) => {
    const m = /language-([\w+#-]+)/.exec(el.className);
    if (!m) return "none";
    const lang = aliases[m[1]] || m[1];
    if (!hljs.getLanguage(lang)) return "missing";
    el.innerHTML = hljs.highlight(el.textContent, { language: lang, ignoreIllegals: true }).value;
    el.classList.add("hljs");
    return "done";
  };
}

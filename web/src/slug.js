// GitHub's heading ids (github-slugger): lowercase, drop punctuation except - and _, each space
// becomes a dash (not merged), repeats get -1, -2… Links written for GitHub land in the same place.
// `counts` is reset by the caller at the start of each document.
export function makeSlugger(counts) {
  return (s) => {
    let base = String(s).trim().toLowerCase()
      .replace(/[^\p{L}\p{M}\p{N}\p{Pc} -]/gu, "")
      .replace(/ /g, "-");
    if (!base) base = "section";
    let slug = base;
    let n = counts.get(base) || 0;
    while (n && counts.has(slug = `${base}-${n}`)) n++;
    counts.set(base, n + 1);
    if (slug !== base) counts.set(slug, 1);
    return slug;
  };
}

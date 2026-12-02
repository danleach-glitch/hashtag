// Lazy-loaded only when a document has code blocks: the ~40 common languages.
// Anything rarer loads highlight-all.js (every language) on demand.
import hljs from "highlight.js/lib/common";
import { install } from "./highlight-core.js";

install(hljs, "hljsHighlight");

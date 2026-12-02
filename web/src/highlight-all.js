// Every highlight.js language (~190), loaded only when a document uses one outside the common set.
import hljs from "highlight.js";
import { install } from "./highlight-core.js";

install(hljs, "hljsHighlightAll");

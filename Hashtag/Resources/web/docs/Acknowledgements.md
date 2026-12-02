# Acknowledgements

Hashtag is built on these open-source projects. Thank you to everyone who works on them.

| Project | Used for | Licence |
| --- | --- | --- |
| [markdown-it](https://github.com/markdown-it/markdown-it) | Markdown parsing and rendering | MIT |
| [markdown-it-footnote](https://github.com/markdown-it/markdown-it-footnote) | Footnotes | MIT |
| [markdown-it-anchor](https://github.com/valeriangalliat/markdown-it-anchor) | Heading links | Unlicense |
| [markdown-it-task-lists](https://github.com/revin/markdown-it-task-lists) | Task lists | ISC |
| [markdown-it-front-matter](https://github.com/ParkSB/markdown-it-front-matter) | Front matter | MIT |
| [@mdit/plugin-tex, @mdit/plugin-alert](https://github.com/mdit-plugins/mdit-plugins) | Maths and GitHub-style alerts | MIT |
| [highlight.js](https://github.com/highlightjs/highlight.js) | Code highlighting | BSD-3-Clause |
| [KaTeX](https://github.com/KaTeX/KaTeX) | Maths typesetting | MIT |
| [KaTeX fonts](https://github.com/KaTeX/katex-fonts) | The letters and symbols in maths | SIL Open Font License 1.1 |
| [Mermaid](https://github.com/mermaid-js/mermaid) | Diagrams | MIT |
| [DOMPurify](https://github.com/cure53/DOMPurify) (inside Mermaid) | Diagram sanitising | MPL-2.0 or Apache-2.0 |
| [js-yaml](https://github.com/nodeca/js-yaml) | Reading front matter | MIT |
| [esbuild](https://github.com/evanw/esbuild) | Building the renderer (not shipped) | MIT |
| [XcodeGen](https://github.com/yonaskolb/XcodeGen) | Generating the Xcode project (not shipped) | MIT |

Each library's licence text ships with its package; see the links above.

Mermaid and KaTeX bring their own dependencies (D3, dagre, cytoscape, elkjs, DOMPurify and others). Every bundled package and its full licence text is listed in **About Hashtag → Third-Party Licences**, generated at build time from the packages themselves. elkjs (version 0.12.0 is the one inside Mermaid) is licensed under EPL-2.0; its source is at <https://github.com/kieler/elkjs> (tag 0.12.0), and it is built from the Eclipse Layout Kernel, <https://github.com/eclipse/elk>.

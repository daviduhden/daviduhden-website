# David Uhden Collado Website

This repository contains the hand-authored static website of David Uhden Collado, including English and Spanish pages, articles, service information, and a DuckDuckGo OpenSearch shortcut that avoids AI summaries. The site is served as files and has no package manifest, framework, or local compilation step.

## Repository layout

- `index.html` and `index-es.html` are the English and Spanish home pages; `blog*.html`, `services.html`, and `servicios.html` are other top-level pages.
- `articles/` contains paired language versions where available. Keep translations linked and dated consistently.
- `styles.css` is the shared site stylesheet. `ddgnoai/` is a separate OpenSearch landing page with its own `styles.css` and `opensearch.xml`.
- `images/` holds local artwork and previews. The terminal favicons at the root adapt to the browser's color scheme. See [the artwork instructions](docs/ARCHITECTURE.md#icons-and-favicons) for the editable sources and export commands.
- The OpenBSD installation guide starts with the official amd64 image and describes how to build a custom USB image locally.
- `feeds/`, `data/`, and `templates/` hold generated RSS, article metadata, and reference templates.
- `scripts/` contains Perl and shell tools for updating feeds, rebuilding the sitemap, converting assets, and validating the site.
- `redirect.js` is a standalone optional browser script; published pages do not load it automatically.
- `.github/`, Markdown documentation (`*.md`), agent instructions, `docs/`, test files, and development configuration are repository-only and are omitted from site archives and server synchronization.

## Technologies and requirements

The public site uses semantic HTML, CSS, local images, and the browser's OpenSearch support. Maintenance tools are Perl and shell scripts; the main site validation and test suite use the tools listed in `AGENTS.md`. No dependency installation is needed to browse the files locally: open `index.html` or serve the repository root with a static web server.

## Updating pages and articles

Edit each language's HTML directly. Keep relative navigation and asset paths for the mirrors, reciprocal language links, titles in `data/articles.json`, and the two manual blog listings in sync. Preserve the first article `<time>` to keep the existing RSS publication date. Show revisions separately and update `article:modified_time` in both editions.

Run `perl scripts/rebuild-feeds.pl` to refresh both committed RSS channels. Their links and thumbnails use the canonical host. GUIDs keep their original paths. Run `perl scripts/rebuild-sitemap.pl` when public HTML paths change. See [the maintenance map](docs/ARCHITECTURE.md) for mirror options and the diagram export procedure.

## Styles and browser behavior

Main pages load the root `styles.css` and the OpenSearch shortcut loads `ddgnoai/styles.css`. Preserve the light and dark palettes, print styles, responsive rules, skip link, keyboard focus indicators, forced-colors support, and reduced-motion behavior. The OpenSearch landing page links to a separate XML search description.

## Validation

Run the existing tests with `prove -lr t` from the repository root. Consult `AGENTS.md` for available HTML, CSS, JavaScript, Perl, and shell syntax checks. Review both English and Spanish pages and inspect desktop and narrow layouts. Do not run asset conversion scripts unless the corresponding generated asset is intentionally being updated.

## Archive and deployment

The manually dispatched archive workflow creates and signs a source snapshot. It excludes repository documentation (all Markdown files), VCS metadata, agent instructions, development tooling, tests, caches, generated archive output and any `files/*.img` files. The separate [`scripts` repository](https://github.com/daviduhden/scripts/blob/main/debian/sync-website.bash) documents Debian server synchronization. A local deletion here does not remove a copy from a running mirror. Keep Git metadata out of the public document root.

## License

See `license.html` and `licencia.html` for the site's published license information. Individual scripts, stylesheets, and other assets may have separate notices; check each file before reuse.

## Contributing

Read [CONTRIBUTING.md](CONTRIBUTING.md) before proposing changes. Use GitHub issues and pull requests for public project discussion. Report sensitive conduct concerns privately through the contact details published on the site.

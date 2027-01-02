# Website architecture and maintenance map

## Site model

This repository is the source for a hand-authored static site. Published HTML
is checked in and served directly; there is no template engine, package
manifest, asset compilation step, or deployment definition here. English and
Spanish pages are separate files, with language alternates linked in each
page's metadata and visible language switch. Relative internal links are
intentional because the same content is served from HTTPS, Tor, and I2P mirrors.

`templates/` holds manual examples and is not consumed by a generator.
`data/articles.json` is a manually maintained article-pair/title registry used
by `t/integrity.t`; the feed and sitemap scripts discover HTML independently.
`feeds/*.xml` and `sitemap.xml` are generated committed artifacts. The scripts
under `scripts/` maintain those files and provide optional media conversion and
validation helpers. No published page loads JavaScript. The standalone
`redirect.js` language preference helper is linked from license pages, while
JSON-LD in the home pages is data, not executable JavaScript.

## Dependency map

```text
hand-authored page HTML ──loads──> styles.css
       │                         └─ article pages use relative stylesheet paths
       ├── article header metadata ──> scripts/rebuild-feeds.pl ──> feeds/*.xml
       ├── public HTML paths ─────────> scripts/rebuild-sitemap.pl ──> sitemap.xml
       ├── paired titles/files ───────> data/articles.json ──checked by t/integrity.t
       └── license pages link to standalone redirect.js for download

ddgnoai/index.html ──loads──> ddgnoai/styles.css
       └── OpenSearch description ──> ddgnoai/opensearch.xml

scripts/validate-agent-knowledge.pl ──read-only policy and instruction gate
scripts/*.pl and scripts/*.sh ──manual maintenance; archive.yml runs in GitHub Actions
```

## Dates, feeds and mirrors

The original publication date in `article:published_time` can predate the
edition delivered to RSS subscribers. Keep the first `<time datetime>` in
`#article-header` and the corresponding date in the manual blog listings
stable. The generator requires this date, uses it for the RSS `pubDate` in
GMT and sorts by descending date, then ascending slug. Keep revisions in the
second visible date and `article:modified_time`. They update `atom:updated`
and the latest revision sets `lastBuildDate`. Neither timestamp is taken
from the filesystem.

The two RSS 2.0 channels use the language, article heading, description
(with lede and paragraph fallbacks), and preview metadata from HTML.
Their canonical links, self links and thumbnails work in external readers.
The existing identifiers remain `/articles/slug.html` with
`isPermaLink="false"`. Run `perl scripts/rebuild-feeds.pl` without options
for committed feeds. In a separate mirror tree, `--base-url URL` can keep
feed navigation and preview requests on that mirror. `--relative-links`
restores root-relative URLs for readers that understand them. Both options
write to the same filenames. Neither changes identifiers.

The sitemap generator scans public HTML, skips `.git/`, `archive/`,
`templates/` and the root `tmp/`, maps `index.html` to a directory URL and
omits guessed modification dates. Both generators replace each file through
a temporary file in its destination directory.

## Diagrams and previews

Edit the SVGs in `images/` directly. Shared diagrams use technical names,
symbols or numbers. Translate other labels in the matching `-es.svg`.
Each figure uses `img.diagram` with a 4:3 viewBox, localized alternative
text, a caption and a nearby prose explanation. Keep fonts local and reserve
space with the CSS aspect ratio. Inspect each changed SVG at full and narrow
widths before publication.

Export just the first diagram of each article to a 500 × 375 PNG for
`og:image` and `media:thumbnail`. The following example replaces one preview.
Repeat for each translated version of a changed lead figure.

```sh
sh scripts/svg2png.sh --replace images/openbsd-disk-layout.svg
```

Add `<!-- svg2png: skip -->` on its own line after the XML declaration
for figures used only in HTML. Update the preview dimensions and
localized `og:image:alt` if the illustration changes. Regenerate RSS after
editing image URLs or sizes.

The home pages use the same local `picture`. Keep the original square
`images/me.png` as the fallback and use it as the source for both WebP
densities. Regenerate the two files only when the portrait changes.

```sh
cwebp -resize 627 627 -q 90 -m 6 -sharp_yuv -metadata none images/me.png -o images/me-627.webp
cwebp -q 90 -m 6 -sharp_yuv -metadata none images/me.png -o images/me.webp
```

The guide in `articles/openbsd-install-fat32*.html` starts with the official
amd64 release image. The custom image exists only on the reader's machine.
When updating it, compare the release's `distrib/amd64/iso/Makefile`,
`distrib/miniroot/install.sub` and `fw_update(8)` with both language versions.
Keep the sector arithmetic, shell commands, two SVGs and preview aligned.

## Icons and favicons

The transparent terminal marks in `favicon.svg` and `favicon-dark.svg`
use the foreground and link colors of their respective themes. Keep the
same geometry and `viewBox` in both. Each HTML head starts its icon list
with the ICO fallback, then offers both SVGs using `media` and `sizes="any"`.
The search page and reference templates use the same relative links as
articles. Refresh the ICO from the light mark with librsvg and ImageMagick 7.

```sh
mkdir -p tmp
rsvg-convert --width=256 --format=png --output=tmp/terminal.png favicon.svg
magick tmp/terminal.png -strip -define icon:auto-resize=64,48,32,24,16 favicon.ico
```

The D.U.C. logo in `images/logo.svg` is the editable source for the
1000 × 1000 `images/logo.png` used in home and blog previews. It has its
own circular background and uses Symbola. Keep the existing PNG alongside
the SVG. When changing the logo, make sure Symbola is available locally,
then run `sh scripts/svg2png.sh --replace images/logo.svg` and inspect
the letters and spacing. The helper recognizes the filename `logo.svg`
and exports it at 1000 pixels without adding a directive to the artwork.

Icon sources under `images/` contain `<!-- svg2png: width=80 -->` on
its own line. Keep the background transparent. Use the dark theme's
pseudo-element filters for monochrome marks and colored glyphs. Preserve
the colors of flags and the details inside each symbol. The text of a
link must still identify its target without the icon.

`sh scripts/svg2png.sh images` renders missing PNGs with librsvg. A
directory scan honors the skip directives. The default width is 500.
Use `sh scripts/svg2png.sh --replace images/email.svg` to replace one
edited export. A direct filename explicitly selects even a skipped SVG.
New files use a hard link on the destination filesystem to avoid overwriting
concurrent work.

Run `sh scripts/html2ogg.sh path/to/article.html` only when a recording is
requested. It prompts for a voice and checks each conversion stage in a
private directory under `TMPDIR` or `/tmp`. Perl stages the finished OGG
beside its destination and renames it over the previous recording only
after a successful copy.

## External references

`scripts/validate-website.pl` resolves this site's own URLs locally.
Only an explicitly enabled external check calls `scripts/SiteLinks.pm`.
The module refuses proxy environments, checks public addresses and pins
the resolved destinations for each HTTPS redirect. Review inconclusive
results and proposed changes manually. The checker never rewrites external
URLs or submits the addresses to a third party for archive lookup.

## Styles and browser behavior

`styles.css` is hand-maintained and shared by the site's pages. Its custom
properties in `:root` define the light and dark palettes, spacing, widths, radii, shadows,
and focus treatment. Layout and component rules consume those tokens. The
article table of contents uses CSS counters and semantic list markup; its
`toc-level-3` and `toc-level-4` classes must stay aligned with the heading depth
and list markup authored in article pages. A `17em` preferred column width
lets the list collapse to one column. At `35em` and below, gutters and cell
padding shrink. Scrollable regions surround wide native tables and preserve
keyboard access. Images are fluid and the home portrait uses `clamp()`. Reduced-motion,
print, and forced-colors rules are part of the existing accessibility behavior.

`ddgnoai/styles.css` is a separate stylesheet for the local search landing page;
it does not inherit `styles.css`. `ddgnoai/opensearch.xml` supplies browser
search-engine metadata for that page. Search submissions and suggestions use
DuckDuckGo's remote `noai.duckduckgo.com` endpoints, so search terms are sent to
that service when the feature is used. Do not assume rules from the main sheet
apply to this sub-site.

`redirect.js` is a standalone browser helper linked from the license pages; no
published page loads it automatically. If run, it reads `navigator.languages`
(or `navigator.language`) and chooses Spanish when any preferred language starts
with `es`, otherwise English. It redirects only through the existing
`.lang-switch` alternate link, and avoids redirecting when the URL has a query
or fragment, when the referrer is same-origin, or when the document already
matches the preferred language. It stores no preference and makes no network
request of its own. The selector and `hreflang` values therefore form a
contract with page markup; adding storage or changing redirect conditions would
change privacy or navigation behavior.

The pages use local styles and assets and do not include third-party scripts,
fonts, analytics, or remote embeds. No Content Security Policy or HTTP response
header configuration is present in this repository; hosting-layer headers
cannot be inferred from these sources.

## Configuration and automation

| File | Consumer and effect |
| --- | --- |
| `dprint.json` | Pins the dprint formatter's TypeScript, CSS, and JSON plugins and sets 80-column/LF formatting. JSON does not allow comments; keep the explanation here. |
| `.stylelintrc.json` | Enables CSS syntax and duplicate-selector/property checks. The duplicate-property exception preserves adjacent fallback declarations with different syntaxes. JSON does not allow comments. |
| `.htmltest.yml` | Configures offline HTML checks for structure, internal links, anchors, images, and metadata. External, mail, and telephone targets are excluded; custom protocols are ignored. |
| `.perlcriticrc` | Sets Perl::Critic severity 3 and documents each disabled policy beside the exception. |
| `.gitattributes` | Sends archive tarballs and disk images through Git LFS and prevents text conversion for those binary objects. |
| `.gitignore` | Excludes temporary reports and scratch files under `tmp/`. |
| `robots.txt` | Permits crawler access and advertises the HTTPS sitemap; it is a crawl directive, not an access-control mechanism. |
| `data/articles.json` | Associates article keys with paired filenames and localized titles; it is validated against pages but is not a generator input. |
| `docs/spelling/en_US`, `docs/spelling/es_ES` | Reviewed, case-sensitive vocabulary for proper names, technical terms and multilingual passages. Entries are literal UTF-8 strings, one per line. Comments begin with `#`. |
| `scripts/openbsd-tools.txt` | Informational mapping from validator/conversion tools to OpenBSD ports; scripts do not parse it. |
| `ddgnoai/opensearch.xml` | Declares the search and suggestions endpoints used by browser search integration. |
| `.github/workflows/agent-knowledge-validation.yml` | Read-only manual agent-knowledge worktree gate; see `docs/agent-knowledge-validation.md`. |
| `.github/workflows/shell-analysis.yml` | Manual offline maintenance tests and ShellCheck on tracked shell files. Only the analysis job can upload SARIF. |
| `.github/workflows/archive.yml` | Runs only on manual dispatch. It creates and signs a source archive, retains previous LFS pointers and pushes a direct child of the selected `main` revision. It is not a site test, build, or publishing workflow. Its triggers and write permissions are operationally significant. |

The archive workflow installs tools and accesses `SIGNIFY_KEY` only in its GitHub
Actions environment. It attempts source retrieval through clearnet, then Tor,
then a distribution package. The repository exposes no web-server, hosting,
deployment, CSP, or response-header configuration. All three workflows run on
manual dispatch. Keep archive signing separate from validation.

The archive excludes GitHub and maintainer documentation (all Markdown files),
repository metadata, agent instructions, development tooling, tests, caches,
and archive output. The archive exclusion and Git LFS pattern for
`files/*.img` remain in place for possible future disk images. The Debian
sync operates separately and has its own exclusion rules.

## Maintenance boundaries

- Edit article pages as the content source. Keep language pairs, canonical and
  alternate metadata, visible language links, and relative asset paths aligned.
- Update `data/articles.json` when article filenames or `<h1>` titles change;
  tests validate both directions of this mapping.
- Regenerate feeds and sitemap with their Perl scripts only when source pages
  change. Never hand-edit generated XML.
- Treat `redirect.js` class names and `hreflang` attributes as a shared
  HTML/JavaScript contract.
- Preserve skip links, focus styles, `main#site-main`, semantic tables, image
  alternatives, fluid image rules, and reduced-motion/forced-colors styles.
- Spelling checks need the `en_US` and `es_ES` Hunspell dictionaries. When
  installed in a nonstandard location, set `DICPATH` for the command. The
  validator recognizes complete terms before the dictionaries split model
  numbers and hyphenated names. Review new entries in context. Local
  `.hunspell/en_US` and `.hunspell/es_ES` word lists remain optional.
- `validate-website.pl` defaults to in-place apply mode. Use `--check` or
  `--check-all` for read-only checks; the generator scripts write tracked files.
- `t/00-syntax.t` parses maintenance scripts; `t/integrity.t` checks live
  content relationships; generator tests use temporary fixtures; and
  `t/reproducible.t` verifies generated outputs in a temporary repository copy.
- The workflow requires a fast-forward update to `main`. The files
  under `archive/` are generated signed artifacts and must not be edited by hand.

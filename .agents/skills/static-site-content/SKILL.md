---
name: static-site-content
description: Add or edit hand-written HTML pages, articles, navigation, metadata, and local assets, then register the content and run the appropriate checks.
---

# Static site content

## When to use this skill

Use this skill when you need to:

- add or edit a root page such as `index.html`, `blog.html`, `services.html`, or
  `license.html`;
- add or edit an article under `articles/`;
- change navigation, footer, page metadata, canonical URLs, or social metadata;
- add or replace a local image or stylesheet reference;
- register a new article for the bilingual index, blog listing, feeds, or
  sitemap.

Use `bilingual-page-consistency` as well whenever a page has an English/Spanish
counterpart. Use `feeds-and-sitemaps` for the generation step, and
`web-quality-and-publishing` for validation or publishing questions.

For the Chat Relay on the services pages, preserve the complete public connection
link, including its fragment, in both languages. Escape ampersands in HTML
and verify the copied text matches the operator-provided address.

SimpleX Chat group invite links on the home pages use the full
`simplex:/contact#/` form with percent-encoded `smp` and `data` payloads. Keep
the complete value in both language pages, escape `&` as `&amp;`, and verify the
URL itself contains no line break even when tidy places the quoted attribute on
its own indented line. Do not confuse an invite link with the `smp://`/`xftp://`
server addresses or the `https://smp.uhden.dev/r#...` Chat Relay link documented
on the services pages.

## Before editing

1. Read `AGENTS.md`.
2. Run `git status --short`. Preserve unrelated changes; do not reset or clean.
3. Identify the counterpart page. Check `data/articles.json` for articles and the
   filename mapping in `bilingual-page-consistency`.
4. Read the nearest existing page of the same type. Follow its structure rather
   than inventing a new layout.
5. Check whether `feeds/*.xml` or `sitemap.xml` are already modified. If they
   are, find out why before regenerating them.

## Page structure

All public pages are hand-written. The shared skeleton is:

```html
<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8">
  <meta name="viewport" content="width=device-width, initial-scale=1.0">
  <title>...</title>
  <link rel="icon" href="./favicon.ico" type="image/x-icon">
  <link rel="icon" href="./favicon.svg" type="image/svg+xml" sizes="any"
        media="(prefers-color-scheme: light)">
  <link rel="icon" href="./favicon-dark.svg" type="image/svg+xml" sizes="any"
        media="(prefers-color-scheme: dark)">
  <link rel="stylesheet" href="./styles.css">
  <!-- optional RSS link, description, canonical, hreflang, Open Graph -->
</head>
<body>
  <a class="skip-link" href="#site-main">Skip to main content</a>
  <header id="site-header">...</header>
  <main id="site-main" tabindex="-1">...</main>
  <footer id="site-footer">...</footer>
</body>
</html>
```

Rules that the repository already follows:

- Use UTF-8, one `<h1>` per page, and a heading order without skipped levels.
- Root pages use `./` paths. Files in `articles/` use `./../` for shared assets
  and `./../index.html` for site navigation. Sibling article links are
  `./other-article.html`.
- Do not introduce root-absolute internal paths such as `/styles.css`. The Tor
  and I2P mirrors are served from other origins.
- Canonical URLs are absolute under `https://uhden.dev/`. The English home page
  canonical is `https://uhden.dev/`; other pages use their exact filename.
- `og:url` must equal the canonical. `og:type` is `article` for articles and
  `website` for other pages.
- Head `hreflang` alternates are absolute. The visible language switch is
  relative and uses `class="lang-switch" rel="alternate"` with matching
  `hreflang` and `lang` for the target language.
- Keep the skip link, `<main id="site-main" tabindex="-1">`, localized
  navigation labels, table `<caption>` and `scope` attributes, form labels,
  `<time datetime>`, and meaningful image `alt` text.
- Keep assets local. Do not add CDN scripts, remote fonts, trackers, or
  third-party embeds.
- Keep maintainer Markdown, agent instructions, tests, and development settings
  at repository scope rather than linking them as site content. The archive
  workflow excludes all Markdown files (`*.md`) and other known internal paths,
  while the Debian sync filters omit their own documented internal paths; leave
  documentation tracked in GitHub and do not hide these files with `.gitignore`
  rules.
- Keep images fluid. Rely on the existing `max-width: 100%`, `height: auto`, and
  `.home-portrait` `clamp()` rules. Do not add fixed `width`/`height` attributes
  or fixed pixel widths; the image must scale with the viewport.
- Keep both home pages' WebP `srcset` candidates in sync. The original
  `images/me.png` remains the fallback and the source for the two exports.
  Use the `cwebp` commands in `docs/ARCHITECTURE.md` and translate the
  alternative text on the `img`.

Title separators and RSS link titles vary by page type in the existing site.
Follow the nearest page instead of normalizing the whole site.

## Mirror endpoints

The two home pages, `index.html` and `index-es.html`, are the only pages that
list the external mirrors for The Cypherpunk Handbook: the clearnet site plus
the Tor onion and I2P hosts. The onion host in these link lists is the handbook
mirror, not one of the service onion addresses documented in
`services.html` / `servicios.html`; do not change those when updating the
handbook mirror.

When a handbook endpoint changes, update both home pages in the same change so
the bilingual pair stays factually identical, then coordinate with the handbook
repository, which publishes the same onion host in its `index.html` and
`contribute.html`. No generator rewrites these links, and `t/integrity.t` does
not detect a stale host.

## Article structure

An article uses the same outer page skeleton plus this inner structure:

```html
<main id="site-main" tabindex="-1">
  <article>
    <header id="article-header">
      <p class="kicker">Category</p>
      <h1>Article title</h1>
      <p class="meta">By David Uhden Collado<br>
        Edition of <time datetime="2026-08-28">August 28, 2026</time> ·
        Revised <time datetime="2027-01-02">January 2, 2027</time></p>
      <p class="lede">One-sentence summary.</p>
    </header>
    <nav class="toc" aria-label="Table of contents">...</nav>
    <section>
      <h2 id="section-id">Section heading</h2>
      ...
    </section>
  </article>
</main>
```

The feed generator depends on these markers:

- `<html lang="...">` selects the feed language.
- The first `<h1>` inside `<header id="article-header">` becomes the feed title.
- The first `<time datetime="...">` is required. Preserve the existing
  edition date and its counterpart in the blog. Keep the documented original
  publication in `article:published_time`. On revision, update the second
  visible date and `article:modified_time` in both languages.
- `<meta name="description">` is the preferred feed summary. If it is absent,
  the generator falls back to `.lede` and then the first paragraph.
- The filename without `.html` becomes the slug.
- The first diagram provides a local PNG preview for `og:image` and RSS.
  Follow the export procedure in `docs/ARCHITECTURE.md`. Reference SVGs in
  HTML via `<figure>` with `<img class="diagram" loading="lazy">`, useful
  localized `alt` and a `<figcaption>`. Reserve space with the 4:3 CSS ratio.

Use `tabindex="0"` on scrolling `pre` blocks. Keep a wide table inside
`div.table-scroll` with `role="region"`, `tabindex="0"` and
`aria-labelledby` pointing to its caption. Keep the table's native display.

Keep the TOC links and section `id` values in sync. Spanish pages use localized
ids; do not copy English anchors into a Spanish page.

Start code blocks with the first code character immediately after `<code>`.
Do not put a newline, tab, or indentation before it; that whitespace is
significant inside `<pre>` and renders as a blank first line. `t/integrity.t`
checks every `<pre><code>` block in root pages, articles, templates, and
`ddgnoai/`.

Optional footnotes and useful-link asides are placed after `</main>` and before
the footer, as in `articles/systems.html`, `articles/unix.html`,
`articles/ryf-fsdg.html`, and `articles/openbsd.html`. Follow the pattern only
when the article needs it.

`templates/articles.html` and `templates/articles-es.html` are reference
boilerplates. No script consumes them. They contain a TL;DR example that the
current articles do not use, so do not copy it blindly.

`ddgnoai/index.html` is an English-only utility page with its own stylesheet and
OpenSearch description. Preserve its differences; do not force it into the
bilingual page layout.

## Adding an article

1. Create the English article and its Spanish counterpart. Use the existing
   filename convention (`slug.html` / `slug-es.html`, or a translated pair such
   as `systems.html` / `sistemas.html`).
2. Add both filenames and both titles to `data/articles.json`. The
   `title_en`/`title_es` values must exactly match the visible `<h1>` text after
   tags and whitespace are normalized.
3. Add reciprocal head `hreflang` links and the visible language switch. Use the
   exact counterpart filename.
4. Add an entry to both `blog.html` and `blog-es.html`. The blog listing is
   manual, but `t/integrity.t` checks that its dates and order match the article
   `<time>` values and the generated feeds.
5. Regenerate feeds and sitemap using `feeds-and-sitemaps`.
6. Run the validation commands below.
7. Open both pages in a browser and check layout, navigation, anchors, tables,
   and language switching.

## Validation

Run from the repository root:

```sh
perl scripts/validate-website.pl --check
prove t/integrity.t
prove t/reproducible.t
prove t
```

- `--check` is static formatting and validation. It does not run tests.
- `t/integrity.t` checks article registration, `<h1>` title matches, reciprocal
  hreflang, feed targets, and sitemap coverage.
- `t/reproducible.t` checks that committed feeds and sitemap match the
  generators.
- `prove t` is the full regression suite.
- The real check is manual browser inspection. There is no build or preview
  server in the repository.

If you changed only prose inside an existing article and did not touch metadata,
you may not need to regenerate feeds or the sitemap. If you changed the title,
description, date, filename, or language, regenerate and re-run
`t/reproducible.t`.

## Frequent problems

- **New article not registered.** `t/integrity.t` fails because every
  `articles/*.html` file must appear in `data/articles.json`.
- **Title mismatch.** `title_en`/`title_es` must match the `<h1>` exactly,
  including punctuation and accents.
- **Missing reciprocity.** Both pages need a head `hreflang` link to the exact
  counterpart filename.
- **Copied anchors.** Spanish section ids are localized; copying English ids
  breaks the Spanish TOC or creates misleading deep links.
- **Forgotten blog entry.** `blog.html` and `blog-es.html` are not generated.
  `t/integrity.t` catches a missing entry through the order/date comparison, but
  you must still add the human-readable title and link manually.
- **Hand-edited generated files.** Editing `feeds/*.xml` or `sitemap.xml` makes
  `t/reproducible.t` fail.
- **Missing `<time>`.** The generator stops. Recover the existing date from
  the feed or history before rebuilding.
- **Meta description extraction.** The generator accepts mixed quote styles and
  attribute order, including apostrophes inside the description. Keep the
  regression coverage in `t/rebuild-feeds.t` if you change the parser.
- **Absolute internal links.** They work on the clear site but break on the Tor
  and I2P mirrors.
- **Template drift.** Do not add the template's TL;DR section or
  `toc-level-2` classes unless the task explicitly asks for them.

## References

- `AGENTS.md`
- `templates/articles.html`, `templates/articles-es.html`
- `index.html`, `blog.html`, `articles/gpl.html`
- `data/articles.json`
- `t/integrity.t`, `t/reproducible.t`
- `scripts/validate-website.pl`
- `dprint.json`, `.stylelintrc.json`, `.htmltest.yml`

## Maintenance & Continuous Learning

Whenever this skill is used to change the repository, review this skill after
the implementation. Correct procedures that proved wrong, update commands,
paths, configuration and examples, incorporate reusable findings, and remove
outdated assumptions. Review the applicable root and nested `AGENTS.md` files,
specialized agents and related skills; update only the knowledge affected by
the work. Validate local references and run
`perl scripts/validate-agent-knowledge.pl --scope worktree` plus the
applicable project checks. For committed comparisons, use the documented
`--scope range --base BASE_REF --head HEAD_REF` command. The canonical validator
is read-only and is required even when a task restricts execution of project
scripts; this does not authorize running installers or changing the host.
Report checks actually performed. A structural pass does not prove semantic
relevance, and a task is incomplete until synchronization is validated.

---
name: feeds-and-sitemaps
description: Regenerate RSS and sitemap.xml from bilingual HTML, keeping canonical reader links, stable GUIDs, publication dates and revision metadata in sync.
---

# Feeds and sitemaps

## When to use this skill

Use this skill when you need to:

- add a new article or update an existing article's title, description, date, or
  filename;
- change anything under `feeds/` or `sitemap.xml`;
- investigate a feed parse error, missing item, wrong date, duplicate item, or
  sitemap omission;
- change the canonical host or mirror strategy;
- verify that generated artifacts are current.

The HTML content itself belongs to `static-site-content`; translation parity
belongs to `bilingual-page-consistency`; generator internals belong to
`perl-site-generation`.

## Data flow

```text
articles/*.html
  -> scripts/rebuild-feeds.pl
  -> feeds/blog.xml (English) and feeds/blog-es.xml (Spanish)

**/*.html
  -> scripts/rebuild-sitemap.pl
  -> sitemap.xml

t/integrity.t      checks registration, hreflang, feed targets, sitemap coverage
t/reproducible.t   compares working-tree artifacts with fresh generator output
```

`data/articles.json` is not read by either generator. It is test metadata for
`t/integrity.t`. The generators scan the filesystem.

## Article metadata the feed generator reads

For each `articles/*.html` file except `articles/index.html`:

- `<html lang="...">` selects `en` or `es`.
- The first `<h1>` inside `<header id="article-header">` becomes the title.
- `<meta name="description">` becomes the summary, falling back to `.lede` and
  then the first paragraph.
- The first `<time datetime="...">` is the edition already syndicated as
  `pubDate`. Missing or invalid dates stop generation. Preserve this date
  when revising an older article, even when its historical first publication
  in `article:published_time` was earlier.
- A second visible date and `article:modified_time` describe a revision. The
  generator uses the metadata for `atom:updated` (UTC), falling back to the
  edition date when absent. A revision cannot precede the edition.
- A local `og:image` in `images/` provides `media:thumbnail`. Keep
  `og:image:width` and `og:image:height` in sync with the PNG preview.
- The filename without `.html` becomes the slug and the feed link.

Keep those markers intact when editing an article.

## Procedure

1. Run `git status --short`. If `feeds/*.xml` or `sitemap.xml` are already
   modified, determine whether they are stale before regenerating.
2. Finish all article metadata and filename changes first.
3. Regenerate from the repository root:

   ```sh
   perl scripts/rebuild-feeds.pl
   perl scripts/rebuild-sitemap.pl
   ```

4. Inspect the diff:

   ```sh
   git diff -- feeds sitemap.xml
   ```

   Check feed item count, order, links, GUIDs, dates, descriptions,
   `lastBuildDate`, and sitemap additions/removals. Do not hand-edit the result.
5. Run the focused tests:

   ```sh
   prove t/rebuild-feeds.t
   prove t/rebuild-sitemap.t
   prove t/integrity.t
   prove t/reproducible.t
   ```

6. Run the full suite:

   ```sh
   prove t
   ```

7. Optionally run the non-mutating validator:

   ```sh
   perl scripts/validate-website.pl --check
   ```

8. Load the feed in a reader or browser and open a few sitemap URLs. That is the
   real check; the tests are regex- and byte-based and do not parse the XML with
   a full schema validator.

## Feed rules

- Each RSS 2.0 channel has a language, an Atom self link, Atom revision
  metadata and Media RSS thumbnails. There is no separate Atom file.
- Channel title, link and description come from the existing channel,
  before its first item. The generator reads all channels before it
  replaces any file. A missing channel boundary stops generation.
  Replacements are atomic per file. Check both channels after an I/O error.
- The standalone helper reserves `index`, checks for changes made during
  its prompts and prepares both languages before writing. A duplicate in
  either feed requires `--replace`. Preserve the existing identifier,
  edition date, position and extension elements on replacement.
- Use the default canonical links for committed files. GUIDs remain stable:

  ```xml
  <link>https://uhden.dev/articles/slug.html</link>
  <guid isPermaLink="false">/articles/slug.html</guid>
  ```

- For a separate copy of the site use `--base-url URL` to keep links and
  thumbnail requests on a mirror host or path. The alternative
  `--relative-links` writes root-relative URLs. Both overwrite feed files.
  Never change the GUID when changing the base URL.
- Items are sorted by edition date descending, then slug ascending. A slug
  change changes the GUID. There is no item limit.
- `lastBuildDate` tracks the latest revision across all items. An empty
  feed keeps its existing `lastBuildDate`, or uses the Unix epoch if none is
  present. This keeps output deterministic.
- RSS dates use RFC 2822 in GMT. Numeric ISO offsets are handled.
- English and Spanish feeds stay language-separated. If no Spanish feed exists,
  all articles are treated as English.
- Feed detection prefers `feeds/blog.xml` and `feeds/blog-es.xml`; if those are
  absent it looks for `feeds/articles.xml` and `feeds/articles-es.xml`. If no
  supported feed exists, it fails.
- XML escaping is single-pass. Do not introduce double-encoded entities.
- Atomic writes preserve the file mode and leave no `.tmp-*` files.

## Sitemap rules

- The host is hardcoded as `https://uhden.dev` in
  `scripts/rebuild-sitemap.pl`. Changing it requires a code change, a review of
  every canonical URL, and a new generated sitemap.
- The scan skips directories named `.git`, `archive` and `templates` below
  the site root and skips the root `tmp/` directory.
- `index.html` becomes `/`; `sub/index.html` becomes `/sub/`.
- Entries are sorted lexicographically and are deterministic.
- There is no `lastmod`, `changefreq`, or `priority`. Do not fabricate them.
- The XML declaration is exactly `<?xml version="1.0" encoding="UTF-8"?>`.
- Regenerate `sitemap.xml` from HTML. Manual edits fail
  `t/reproducible.t`.

## Validation summary

| Check | What it proves | Limit |
| --- | --- | --- |
| `t/rebuild-feeds.t` | Escaping, order, time zones, language separation, atomic writes, base URL behavior | Fixture content, not the real feeds |
| `t/rebuild-sitemap.t` | URL mapping, exclusions, sorting, mode preservation | Fixture content |
| `t/integrity.t` | Feed links target real articles, each blog feed is language-pure, every article is in the sitemap | Regex-based; only checks `blog.xml` and `blog-es.xml` |
| `t/reproducible.t` | Working-tree feeds and sitemap equal fresh generator output | Uses the working tree, not `git HEAD` |
| `--check` | XML is well-formed and formatted | Does not check feed semantics or external links |
| Manual reader/browser | Real consumption | Not automated |

## Frequent problems

- **Stale artifacts.** Editing an article title or date without regenerating
  leaves `feeds/*.xml` and possibly `sitemap.xml` stale. `t/reproducible.t` will
  fail.
- **Mirror settings in committed output.** Regenerate without arguments to
  restore canonical URLs across the channel, items and previews.
- **Meta description parsing regressions.** The parser accepts the same quote
  character around an attribute value and does not stop at an apostrophe inside
  a double-quoted value. Keep the mixed-quote, reversed-attribute, and
  apostrophe cases in `t/rebuild-feeds.t`. If a description is truncated,
  regenerate and inspect the item text before changing article content.
- **Missing `<time>`.** Recover the edition date from the previous feed or
  Git history. Do not substitute today's date or a filesystem timestamp.
- **Wrong language.** A Spanish article with `lang="en"` is placed in the English
  feed.
- **Hand-edited feeds.** The next rebuild overwrites the edit and
  `t/reproducible.t` fails.
- **Forgotten blog listing.** `blog.html` and `blog-es.html` are manually
  maintained and are not updated by the feed generator. Add the title and link,
  and use the same date and position as the feed item; `t/integrity.t` enforces
  both.
- **Out-of-order blog listing.** Feed order is date descending, then slug
  ascending. The blog listing must use the same order and the same article
  `<time>` date; `t/integrity.t` compares both.
- **Sitemap domain drift.** Canonicals, `robots.txt`, and the generator host must
  agree on `https://uhden.dev`.
- **Templates in the sitemap.** They are excluded by design; do not add them.
- **Articles in `archive/`.** Archived copies are excluded by design.
- **Duplicate or unstable GUIDs.** Do not change a slug casually; it changes the
  item link and GUID.

## References
- `docs/ARCHITECTURE.md` — source, generated-output, dependency, and workflow map.

- `AGENTS.md`
- `scripts/rebuild-feeds.pl`, `scripts/rebuild-sitemap.pl`
- `scripts/update-feeds.pl`
- `feeds/blog.xml`, `feeds/blog-es.xml`
- `sitemap.xml`, `robots.txt`
- `t/integrity.t`, `t/reproducible.t`
- `t/rebuild-feeds.t`, `t/rebuild-sitemap.t`
- `data/articles.json`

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

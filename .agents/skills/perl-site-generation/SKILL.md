---
name: perl-site-generation
description: Maintain the Perl generators and website validator safely while preserving deterministic output, atomic writes, and the fixture-based test suite.
---

# Perl site generation

## When to use this skill

Use this skill when you need to:

- change `scripts/rebuild-feeds.pl`, `scripts/rebuild-sitemap.pl`, or
  `scripts/update-feeds.pl`;
- change `scripts/validate-website.pl`;
- add a maintenance script under `scripts/`;
- debug generator output, XML escaping, dates, file modes, or atomic writes;
- update the TAP tests that cover these scripts.

Use `feeds-and-sitemaps` for the content-level feed/sitemap workflow and
`web-quality-and-publishing` for the validation policy.

## Script inventory

| Script | Role | Writes tracked files |
| --- | --- | --- |
| `scripts/rebuild-feeds.pl` | Rebuilds feeds with canonical links. Accepts either `--base-url URL` or `--relative-links` for mirrors. | Yes, `feeds/*.xml` |
| `scripts/rebuild-sitemap.pl` | Rebuilds `sitemap.xml` from public HTML. | Yes, `sitemap.xml` |
| `scripts/update-feeds.pl` | Interactive one-entry feed updater. Optional `--replace`. | Yes, feeds |
| `scripts/validate-website.pl` | Formats, validates, checks links/spelling, and can run tests and linters. | Yes, unless `--check` or `--check-all` |
| `scripts/validate-agent-knowledge.pl` | Checks the instruction and skill contract. | No |
| `scripts/html2ogg.sh` | Converts one HTML file to OGG speech. Interactive. | Yes, creates `.ogg` |
| `scripts/svg2png.sh` | Converts a single file or a directory of SVGs. | Yes, creates PNGs. Only `--replace file.svg` overwrites. |

Keep `scripts/SiteLinks.pm` next to the validator, including in fixtures.
Git tracks the executable bit on entry points. Invoke tests with `prove` or
`perl`. Local permissions depend on the checkout and umask.

## Before changing a script

1. Read the script header, which contains its usage and license notice.
2. Run `git status --short`. Preserve unrelated changes.
3. Reproduce the current behavior in a temporary fixture. Do not experiment with
   the write scripts in the repository root.
4. Read the matching tests under `t/` and `t/lib/TestSite.pm`.

`TestSite::fixture` creates a temporary repository, copies the real scripts into
it, chmods them to `0755`, and writes fixture files. The scripts derive their root
from `$0`, so they operate on the fixture, not the real tree.
`TestSite::clone_repo` copies the working tree, including uncommitted changes, and
skips `.git`, `archive`, `files`, `images`, and `t` by default.

## Procedure

1. Make the smallest change that solves the problem.
2. Keep `use strict; use warnings;`, core Perl modules, and the existing
   script-relative root detection. Do not add a dependency manifest or require a
   non-core module without explicit approval.
3. Preserve atomic writes: same-directory `File::Temp`, UTF-8 output, mode
   preservation, `rename`, and cleanup of the temporary file on failure.
4. Preserve the ISC-like header and copyright notice in existing files.
5. Check syntax:

   ```sh
   prove t/00-syntax.t
   ```

   This compiles every `scripts/*.pl` with the same Perl that runs the tests and
   runs `sh -n` on every `scripts/*.sh` when `sh` is available.

6. Run focused tests, for example:

   ```sh
   prove t/rebuild-feeds.t
   prove t/rebuild-sitemap.t
   prove t/update-feeds.t
   prove t/links.t
   ```

7. If generator output changed, regenerate the tracked artifacts only when the
   task intends it, then run:

   ```sh
   prove t/reproducible.t
   ```

8. Run Perl::Critic when it is installed:

   ```sh
   perlcritic scripts/*.pl
   ```

   `.perlcriticrc` sets severity 3 and disables specific policies with written
   justifications. Do not add `## no critic` suppressions without a specific
   reason.

9. Run the full suite:

   ```sh
   prove t
   ```

10. Inspect `git diff` and confirm that only intended files changed. Generated
    output changes should be explained by the script change, not by formatting
    noise.

## Invariants to preserve

### Feeds

- Output is byte-reproducible across runs, time zones, and locales.
- Items are sorted by date descending, then slug ascending.
- `articles/index.html` is skipped.
- English and Spanish feeds remain language-separated based on `<html lang>`.
- XML escaping is single-pass. HTML entities are decoded once and re-escaped
  once; `&amp;amp;` is a bug.
- Invalid XML character references become U+FFFD.
- Preserve the first article time for ordering and `pubDate`. Use the
  revision metadata for `atom:updated` and its maximum for `lastBuildDate`.
  An empty feed preserves its existing `lastBuildDate`, or uses the Unix
  epoch if absent.
- Default channel, self, item and preview links use `https://uhden.dev`.
  Keep the original root-relative GUIDs for all base URLs. Strip an old
  mirror prefix before applying a new one. Check repeated runs with the
  same prefix and transitions between URL modes.
- Feed detection prefers `blog.xml`/`blog-es.xml` over
  `articles.xml`/`articles-es.xml` and fails when no supported feed exists.
- Render all channels in memory before replacing the first file. Preserve
  the file mode and remove temporary files on failure. Atomic replacement
  applies to each file separately.

### Sitemap

- Prune `.git`, `archive`, `templates` and the root `tmp/` within the
  repository. An ancestor directory called `archive` must not empty the map.
- `index.html` becomes the directory URL; `sub/index.html` becomes `/sub/`.
- Entries are sorted and deterministic.
- The XML declaration is exactly `<?xml version="1.0" encoding="UTF-8"?>`.
- No `lastmod`, `changefreq`, or `priority` is fabricated.
- The site host is currently hardcoded as `https://uhden.dev`.
- Writes are atomic, preserve mode, and leave no `.tmp-*` files.

### Validator

- Default mode is `--apply`, which rewrites files. Always use `--check` or
  `--check-all` in an agent workflow.
- Keep `--noapply` read-only too. Help goes to stdout with status 0.
  Unexpected arguments and invalid roots are usage errors. Anchor optional
  linters to the selected root, including shell files in `.github/scripts/`
  and workflows with either YAML extension. Propagate child process failures.
- Exit codes are `0` for success, `2` for formatting/validation failure, and `1`
  for tooling or usage errors.
- `--check-all` implies `--check` and internal link checking, runs `prove t/`,
  and runs optional linters when installed.
- Required tools depend on file types: `tidy` for HTML, `xmllint` for XML/SVG,
  `dprint` for CSS/JS/JSON, `jq` for JSON, `curl` for external links, and
  `hunspell` for spelling.
- Optional `--check-all` tools include `vnu`, `stylelint`, `shellcheck`, `perlcritic`,
  `node`, `actionlint`, `htmltest` and `lychee`. Missing tools are reported.
- Read pinned plugins from `dprint.json`. Do not update pins during checks.
  Keep canonical site links local, including fragments in HTML and SVG.
  Only apply an unambiguous change to the matching attribute or CSS URL.
  External redirects are for human review and generated links belong to
  their source generator.
- tidy 5.8 reports `aria-current` as a proprietary attribute. The validator
  explicitly allows only that known diagnostic; every other warning still
  fails. Do not remove `aria-current` or mute tidy warnings globally.
- On OpenBSD, dprint is skipped because it is not ported.
- Link reports are written to the system temporary directory; they are not
  tracked artifacts.

## Shell scripts

`html2ogg.sh` takes one HTML file, asks for a voice and checks the output
of each of `pandoc`, `espeak-ng` and `ffmpeg`. Use a private workspace and
core Perl modules to replace the final OGG by a same-directory rename.
`svg2png.sh` accepts a file or directory and defaults to the current directory.
Keep the single-line directives for widths and SVG-only artwork described in
`docs/ARCHITECTURE.md`. Directory mode uses `find -exec ... {} +` and never
replaces PNGs. The default width is 500, except for `logo.svg`. Keep its
1000-pixel default aligned with the Open Graph metadata of the home and
blog pages in both languages. Only an explicit single-file
`--replace` may replace a PNG. Both scripts reject output symlinks, stage
files on the destination filesystem and use traps for cleanup. Keep the
converter stubs in `t/shell.t` isolated from installed media tools.

Do not run either script as a validation step. They create files next to their
inputs.

## External link policy

Use `--check-links-external` only with explicit permission for direct
network access. The checker ignores curl configuration files and refuses
proxy environment variables. Keep onion and I2P addresses out of DNS.
`scripts/SiteLinks.pm` checks every hop, pins public DNS answers and
allows only HTTPS redirects. Treat blocked requests as unverified.
Review external links manually, even for HTTPS upgrades or a trailing slash.
The validator never edits external URLs or sends them to archive services.
Keep both DNS and HTTP requests simulated in link tests.

## Frequent problems

- **Running generators in the repository root by accident.** They immediately
  rewrite tracked files. Use a fixture or a temporary copy unless the task is to
  regenerate.
- **Mirror overrides in tracked feeds.** Use the default canonical output.
- **Double XML escaping.** Decode entities once, then escape once.
- **Losing file mode.** Keep the existing `chmod` logic in the atomic writer.
- **Leaving temporary files.** Delete the temp file on every error path.
- **Missing `<time>`.** Reject invalid or missing edition dates before
  replacing either feed. Do not derive publication dates from file times.
- **Assuming tests use `HEAD`.** `t/reproducible.t` copies the current working
  tree, including uncommitted changes.
- **Expecting `perlcritic` to run.** It is optional and may be absent. Report it
  as skipped.
- **Assuming `t/links.t` ran.** It skips if `tidy` is absent. Its HTTP
  scenarios replace DNS resolution in a private fixture and use a curl
  stub on an isolated PATH with no live fallback.
- **Interactive updates.** With the generator present, `update-feeds.pl`
  checks the requested slugs and hands off to the generator without writing
  intermediate XML. Standalone mode prompts for metadata. In either mode
  duplicates require `--replace`. Preserve the existing item's date and GUID
  and every unrelated entry. See `t/update-feeds.t` for regression cases.
- **Modifying test sandboxing casually.** Changing `fixture` or `clone_repo` to
  use the real repository root would make write tests mutate tracked files.

## References

- `AGENTS.md`
- `scripts/rebuild-feeds.pl`, `scripts/rebuild-sitemap.pl`
- `scripts/update-feeds.pl`, `scripts/validate-website.pl`
- `scripts/html2ogg.sh`, `scripts/svg2png.sh`
- `t/00-syntax.t`, `t/rebuild-feeds.t`, `t/rebuild-sitemap.t`
- `t/update-feeds.t`, `t/reproducible.t`, `t/links.t`, `t/shell.t`
- `t/lib/TestSite.pm`
- `.perlcriticrc`, `dprint.json`, `scripts/openbsd-tools.txt`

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

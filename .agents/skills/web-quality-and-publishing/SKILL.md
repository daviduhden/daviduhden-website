---
name: web-quality-and-publishing
description: Validate formatting, links, accessibility, security, and CI or archive behavior before publication, and distinguish offline checks from network or deployment actions.
---

# Web quality and publishing

## When to use this skill

Use this skill when you need to:

- choose the right validation command for a change;
- run formatting, link, spelling, accessibility, or security checks;
- interpret a skipped test or optional linter;
- change or review `.github/workflows/archive.yml`;
- answer questions about publication, the archive, or `uhden.dev`;
- prepare a change summary that separates static checks, tests, and real
  browser checks.

## Validation matrix

Run commands from the repository root.

| Layer | Command | What it runs | Mutates tracked files |
| --- | --- | --- | --- |
| Static formatting/validation | `perl scripts/validate-website.pl --check` | `tidy`, `xmllint`, `dprint`, `jq` | No |
| Internal links | `perl scripts/validate-website.pl --check --check-links` | HTML, CSS, SVG, Open Graph, RSS, OpenSearch and sitemap references | No in `--check` mode |
| Full local gate | `perl scripts/validate-website.pl --check-all` | The above, `prove t/`, and optional linters | No tracked files; temporary reports |
| Tests | `prove t` | Repository TAP files | No tracked files |
| Perl lint | `perlcritic scripts/*.pl` | Perl::Critic with `.perlcriticrc` | No |
| CSS lint | `stylelint styles.css ddgnoai/styles.css --config .stylelintrc.json` | Stylelint rules | No |
| CSS/JS/JSON format check | `dprint check` | Pinned dprint plugins | No |
| HTML link check | `htmltest -c .htmltest.yml` | Offline links, anchors, images, metadata | No |
| Offline link check | `lychee --offline --no-progress --root-dir . --exclude-path .git --exclude-path archive --exclude-path tmp --exclude-path ddgnoai/opensearch.xml .` | Local references in supported formats | No |
| External links | `perl scripts/validate-website.pl --check --check-links --check-links-external` | Network requests to remote URLs | No, but uses the network |
| Spelling | `perl scripts/validate-website.pl --check --check-spelling` | `hunspell` with `en_US`/`es_ES` | No |
| Browser | Open the changed pages manually | Layout, language switch, anchors, forms | No |

There is no build step. The committed files are the deployable artifact.

## Formatting and lint configuration

- `dprint.json`: 80-column width, LF line endings, pinned TypeScript, Malva
  (CSS), and JSON plugins. The validator reads the checked-in config without
  updating plugins. It skips dprint on OpenBSD because it is not ported.
- `.stylelintrc.json`: checks unknown at-rules, empty blocks, invalid hex colors,
  duplicate properties/selectors, invalid comments, unknown properties,
  pseudo-classes, pseudo-elements, units, and related syntax.
- `.perlcriticrc`: severity 3. Specific policies are disabled with written
  justifications. Read the file before adding suppressions.
- `.htmltest.yml`: offline checks for doctype, anchors, internal links, images,
  metadata, and generic markup. `CheckExternal` is false. The exceptions
  match actual onion and I2P host suffixes and the `mailto:`, `tel:`,
  `simplex:`, `bitcoin:` and `monero:` schemes. Local filenames such as
  `images/i2p.png` must stay in the scan.
- `tidy` is the HTML formatter and validator: 80 columns, two-space indent, no
  tidy mark, preserved entities, vertical space.

## Skips and coverage limits

Report skips explicitly. A green run is not proof that every layer ran.

- `t/links.t` calls `plan skip_all` when `tidy` is missing. Without `tidy`, link
  checker behavior is untested.
- `t/00-syntax.t` skips shell syntax checks when `sh` is unavailable, but
  `t/shell.t` does not skip.
- `--check-all` prints a warning and skips a missing optional tool: `vnu`,
  `stylelint`, `shellcheck`, `perlcritic`, `node`, `actionlint`, `htmltest`, or `lychee`.
- `prove` is skipped by `--check-all` if it is not installed.
- `--check-links-external` implies link checking and requires curl. Use
  `--check` as well to keep the operation read-only. Check flags do not
  change dprint plugin pins.
- `hunspell` and the configured dictionaries are required only for spelling.
  Review unknown words in context first. The checked-in UTF-8 lists in
  `docs/spelling/` contain case-sensitive technical terms, proper names and
  foreign phrases, one exact entry per line. Use full names like `I2P`
  when tokenization would otherwise yield a stray letter. Keep local Hunspell
  additions under `.hunspell/`. Never accept a whole report automatically.
- `t/reproducible.t` tests the working tree, not `git HEAD`; uncommitted changes
  are included.
- The tests do not parse XML with a schema validator and do not fetch external
  links.
- `t/update-feeds.t` covers replacement of existing entries and historical
  insertions. The full site check is local. ShellCheck and agent knowledge
  validation have separate manual workflows.

## Reviewing link diagnostics

- Canonical site URLs resolve against the local tree. Check case and fragments
  in HTML and SVG. Fix the source for missing generated references.
- The internal checker also reads individual `srcset` URLs. Inspect the
  list of candidates along with the fallback `src` in both languages.
  Density descriptors and commas in data URLs are not paths.
- Lychee does not recognize OpenSearch XML. The single file omitted from
  its input still goes through xmllint and the Perl validator inspects the
  query placeholder and host without sending searches or suggestions.
- Only enable external HTTP requests with explicit authorization. A 404 or
  410 is a missing-resource response. Check the target document before
  replacing it. Authentication, rate limits, server outages and transport
  errors are unresolved, with distinct diagnostics. `scripts/SiteLinks.pm`
  requires a direct connection, checks public addresses at every hop and
  permits only HTTPS redirect destinations. Inspect redirects before
  editing the original link. A successful response alone cannot establish
  that an external fragment exists or that the source supports a claim.

## Accessibility checklist

Preserve the existing patterns:

- skip link at the top of the page, pointing to `#site-main`;
- one `<main id="site-main" tabindex="-1">`;
- one `<h1>` and a logical heading order;
- correct `<html lang>`;
- localized `aria-label` on primary navigation and TOCs;
- `aria-current="page"` on the active root navigation item;
- `aria-labelledby` on footnotes and useful-link asides;
- localized `alt`, captions and preview descriptions for diagrams;
- keyboard access to scrollable code and named table regions;
- table `<caption>` and `<th scope>`;
- `<label for>` on form controls;
- `<time datetime="...">` with human-readable text;
- TOC links that resolve to real ids on the same page.

Known gaps that are not automatically checked: supplementary asides outside
`<main>`, color contrast, and focus order. Images intentionally use fluid CSS
sizing instead of fixed `width`/`height` attributes; keep that behavior. Improve
the page you are already changing; do not launch a site-wide accessibility
refactor as a side effect.

`tidy` 5.8 reports `aria-current` as a proprietary attribute because it predates
that ARIA state. `validate-website.pl` accepts only that specific diagnostic;
all other tidy warnings still fail validation. Do not remove `aria-current` to
silence the warning.

## Web security checklist

- Keep the site static and self-contained. Do not add third-party scripts,
  analytics, remote fonts, or CDN assets.
- The only inline scripts are the JSON-LD blocks on `index.html` and
  `index-es.html`. `redirect.js` exists but is not loaded by any page; do not
  wire it in without an explicit decision about client-side redirects.
- Keep local assets under `images/`, `feeds/`, and `styles.css`. Preserve the
  existing `favicon.ico` and PGP/SSH public keys.
- When updating contact PGP keys, use the same relative links and primary key
  fingerprints on both home pages. Verify the fingerprints with
  `gpg --show-keys --with-fingerprint <public-key-file>`.
- Tor and I2P links intentionally use `http://` and `.onion`/`.i2p` hosts. Do not
  remove them or "upgrade" them to HTTPS.
- `mailto:`, `bitcoin:`, and `monero:` links are intentional. Link tooling skips
  those schemes; do not add them to feeds or the sitemap.
- Canonicals and committed RSS links and thumbnails are absolute. Keep HTML
  navigation relative and existing GUIDs root-relative. Review mirror-specific
  reader requests when selecting a different feed base.
- There is no CSP meta tag, referrer policy, or SRI because there are no remote
  assets. Adding one is a design decision, not a routine formatting change.
- If you introduce `target="_blank"`, add `rel="noopener noreferrer"`.
- Never add private keys, tokens, secrets, or signing material. The files
  `pgp_public_key_rsa4096.asc`, `pgp_public_key_ky1024_cv448.asc`,
  `ssh_public_key_ed25519.pub`, `ssh_public_key_mldsa44_ed25519.pub` and
  `archive/daviduhden-website.pub` are public keys.
- The `ddgnoai/` page has a GET search form to `https://noai.duckduckgo.com/`.
  Preserve its label and hidden parameters unless the task is about that page.

## CI, archive, and publication

The three workflows use `workflow_dispatch`. Run `shell-analysis.yml`
for `prove t` with Tidy and the ShellCheck SARIF upload. Run
`agent-knowledge-validation.yml` for the separate instruction gate.
Reserve `archive.yml` for signed snapshots. All three workflows pin
`actions/checkout` to v7.0.1
(`3d3c42e5aac5ba805825da76410c181273ba90b1`) by full commit SHA; never
replace it with a moving `@v4` or `@v7` tag.

- The archive workflow runs only on manual dispatch. It
  does not run on `push` or `pull_request`.
- It checks out with full history and LFS, installs `clang` and `libbsd-dev`,
  and builds `signify` from the pinned
  `v33` tag (`133c411404447c761b167be4118fc0dad01d30d4`). `clone_signify`
  verifies the checkout's `HEAD` against that commit and fails the attempt on a
  mismatch, then the workflow tries the clearnet clone, the Tor SOCKS proxy, and
  finally the `signify-openbsd` package.
- Preserve the version and commit pins. Do not restore unversioned
  installs or "latest tag" discovery. A dependency-pin update is a reviewed
  change: resolve the release tag and peeled commit from upstream with
  `git ls-remote --tags https://codeberg.org/aperezdc/signify.git` and the
  `refs/tags/vNN^{}` ref pattern, change the values and their comment together,
  and keep triggers, permissions, environment, secret handling, and the
  signing/archive/push logic intact.
- `zizmor` 1.32.0 must report zero findings in regular, pedantic and auditor
  modes. `archive.yml` keeps `permissions: {}` at workflow level and grants
  `contents: write` only to the archive job with a comment. Its `concurrency`
  group uses `cancel-in-progress: true` so a stale archive run cannot overlap
  the next one. Do not hoist the write permission back to the workflow level.
- It stops when the last commit is already an `Archive website...` bot commit.
- It creates a pax/gzip tar excluding all Markdown files (`*.md`), GitHub and
  maintainer documentation, VCS metadata, agent instructions, development
  configuration, tests and caches, archive output, and known editor backups. It
  retains the established `files/*.img` archive omission.
- It signs the `.sha256` checksum, not the tar. The private key is written to a
  temporary file with mode `0600` and removed with `shred -u`.
- It tracks `archive/*.tar.gz` with Git LFS and pushes a direct child
  of the selected `main` revision. The credential helper is scoped to
  the final push and leaves the remote URL unchanged.
- The third-party `actions/checkout` action is pinned by a full commit SHA.

Do not run, dispatch, or edit this workflow as part of content work. Do not
rewrite published history. If asked to change it,
preserve SHA pinning, least privilege, secret isolation, and the no-PR-trigger
property. If archive membership is explicitly requested, preserve all triggers
and signing and fast-forward checks, keep repository documentation versioned in GitHub,
and exclude Markdown documentation with `*.md`. Align other internal-path
exclusions with the Debian sync filter, but do not exclude hidden files broadly,
because site resources may use those names.

`archive/` is workflow-owned. Read-only verification is safe when the tools are
available:

```sh
cd archive
sha256sum -c daviduhden-website.tar.gz.sha256
signify -V -p daviduhden-website.pub \
  -m daviduhden-website.tar.gz.sha256 \
  -x daviduhden-website.tar.gz.sig
```

Publication to `uhden.dev` is not defined in this repository. There is no CNAME,
GitHub Pages workflow, deploy script, rsync target, or server configuration.
Do not invent a deployment command or claim a change was published. If the task
requires publication, ask the repository owner for the actual mechanism.

## Reporting results

In the final response, state:

- which commands actually ran;
- whether each passed, failed, or was skipped;
- which optional tools were missing;
- whether any network access occurred;
- which files changed and which generated artifacts were regenerated;
- which checks were manual browser checks;
- any pre-existing failures or inconsistencies found.

Do not write "all tests pass" when `t/links.t` skipped, optional linters were
absent, or the browser check was not performed.

## Frequent problems

- **Running the validator bare.** The default is `--apply`; it rewrites files.
- **Assuming `--check` runs tests.** It does not; use `prove t` or
  `--check-all`.
- **Assuming `--check-all` is exhaustive.** It skips missing tools and does not
  check external links or perform a browser check.
- **Expecting external links to be checked.** They are skipped unless
  `--check-links-external` is passed, which uses the network.
- **Expecting `t/links.t` to run.** It skips without `tidy`.
- **Expecting automatic CI.** The knowledge and ShellCheck jobs run on
  manual dispatch. The complete website gate runs locally.
- **Treating the archive as a deployment.** It is a signed source snapshot, not
  a release or deploy job.
- **Rewriting published history.** Keep updates fast-forward only. A stale
  archive run needs a fresh manual dispatch from the latest `main` revision.
- **Leaving link reports.** The validator writes a temporary
  `validate-website-links-report-*.txt` in the system temporary directory; it is
  not a tracked artifact.
- **Adding a deploy workflow.** The correct action is to ask for the real
  publication process, not to guess one.

## References

- `AGENTS.md`
- `scripts/validate-website.pl`
- `.github/workflows/archive.yml`
- `dprint.json`, `.perlcriticrc`, `.stylelintrc.json`, `.htmltest.yml`
- `t/00-syntax.t`, `t/links.t`, `t/reproducible.t`, `t/shell.t`
- `archive/`, `.gitattributes`
- `robots.txt`, `sitemap.xml`
- `index.html`, `index-es.html`, `ddgnoai/index.html`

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

## Archive revision checks

Check the dispatch SHA against remote main after checkout and immediately
before publication. The committed tree must retain every input outside the
tar, checksum and signature. A stale run must be dispatched anew from the
current main revision. Only a direct child of the dispatch revision
can pass the guard. Use an ordinary push so Git rejects any competing
update after the last check. Verify the guard offline
with `prove t/archive-source.t`, without running the archive workflow.

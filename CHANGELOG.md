# Changelog

All notable changes to Verne will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [0.4.0] - 2026-12-30

Coming from 0.3.0, a build may stop or print a warning where a mistake used
to go unnoticed: the message tells what to correct. Some things also change
without a message:

- The anchors of some headings and the addresses of some tag pages, mostly
  those with accents or punctuation. Links to them may need an update.
- A file in the `static/` directory of the site wins over the one of its
  theme that has the same path.
- The projects in `site.projects`, and their order.
- A YAML text with quotes in its middle: `Use "make # all" first` is now cut
  at the `#`, and the list item `- Say "note: hi"` is now a map. Put the whole
  text in quotes.
- The dates with an offset, now converted to UTC in the sitemap, the feeds,
  the JSON-LD and the layouts of `format_date` that print a zone.
- The `lastmod` key of a page, now used in the sitemap, the feeds, the JSON-LD
  and `page.lastmod`, which always repeated `date`.
- `site.base_url` always ends with a slash: a theme that adds its own after a
  `baseURL` written without one now gets two.
- The `truncate` and `length` filters count characters instead of bytes.

### Added

- Drafts: a page with `draft: true` is left out of every output, unless
  `verne build` or `verne server` gets `-D`/`--drafts`. The key used to be
  ignored (#38).
- `holdFuturePages: true` in `verne.yaml` leaves out the pages dated in the
  future until the site is built after their date (#38).
- Strikethrough in Markdown: `~~text~~` is rendered as `<del>` (#40).

### Changed

- Builds of sites with many code blocks are much faster: the code blocks of
  all pages are now highlighted with one `chroma` process per language (per
  500 blocks) instead of one process per block, and up to 8 processes at a
  time (#33). The `markdownify` filter still starts one process per block.
  The HTML is unchanged.
- The build warns about the unknown keys of `verne.yaml`, with the known key
  that looks like them (`baseUrl` → `baseURL`), and about taxonomies other
  than `tags`. It also warns when `baseURL` is missing (#34), or has a path,
  because a site must be served from the root of a domain (#29).
- A `baseURL` with a `?` or a `#` stops the build: it gave broken addresses.
- The build stops when `frontmatter`, `llms`, `params`, `permalinks` or
  `taxonomies` is not a map in `verne.yaml`, such as `llms: false`. The
  setting used to be ignored.
- `enableEmoji` is no longer a key of `verne.yaml`: it was documented but did
  nothing. Type the emoji itself (#26).
- A NUL character in a Markdown source is now rendered as U+FFFD, as
  CommonMark requires.
- A page whose date cannot be read now stops the build, with the file, the
  key and the value. The date used to be ignored. A page without a date is
  still valid (#14).
- Tags that differ only by case are now one tag, shown with its most used
  spelling, in the pages, the feeds, the sitemap and the tag cloud (#16).
- The `slugify` filter now gives the address Verne writes tag pages to.
  Accented Latin letters lose their accent (`Été` → `ete`), `C++` and `C#`
  become `cplusplus` and `csharp`, other letters are kept (`日本`), and the
  filter now drops punctuation instead of turning it into a dash (`node.js`
  → `nodejs`). Tag pages whose name has such characters may move, as may
  those with several spaces or dashes in a row, which now count as one
  (#16).
- The build stops when two different tags lead to the same address, or when
  a tag has no letter or digit. They used to overwrite each other. An empty
  tag (`null`, `""`) stops the build too; its page used to replace the list
  of tags (#16).
- The build stops when `tags` is not a list, such as `tags: go`. The page
  used to lose its tags without a message.
- YAML lists and maps can be written on one line: `tags: [go, web]`,
  `taxonomies: {tag: tags}`. They used to be read as text, without a
  message. The build stops, with the line, on one that cannot be read. A
  text that starts with a bracket may need quotes: `title: "[WIP]"` (#21).
- The build stops when a setting that expects a text, such as `baseURL`,
  `edit_url`, a permalink, a `url` of `summary` or `params.tagline`, is a
  list or a map. The same goes for `ogImage` in a page. An address that is
  `true` stops it too; `false` still turns the setting off.
- The build stops when `frontmatter.date` in `verne.yaml` is not a list, such
  as `date: pubDatetime`. It used to be ignored.
- The build stops on a YAML text whose quote is not closed on its line, or is
  followed by something else (`"Foo" and "Bar"`). The text used to keep some
  of its quotes.
- The build stops when two pages have the same address, such as `x.md` and
  `x/_index.md`, or when a page has the address of a generated tag page. One
  used to replace the other. Addresses that only differ by case count as the
  same: macOS and Windows would mix them up. A file of `static/` can still
  replace a page (#23).
- The build stops when a page without a date is in a section whose permalink
  uses `:year`, `:month` or `:day`. It used to be written under `/0/00/`.
- YAML integers whose text would be lost, such as `007` or `+1`, are now
  kept as text, as are `E`, `E30` or `3E`, which used to be decimals.
- A number other than 1 at the start of a line no longer cuts a paragraph
  to open a list, as in CommonMark.
- An unknown field of `page`, `site`, `site.stats`, `page.file`, `loop` or
  `now` stops the build, with its position: `{{ page.titel }}` used to print
  nothing. Only `is defined` accepts one. Your own keys, in `page.params` and
  `site.params`, can still be missing, and an index on a missing one, such as
  `page.params.authors[0]`, now gives `none` instead of stopping the build
  (#35).
- `is none` no longer hides an error in what it tests, such as a field of a
  text (`page.params.author.url` when `author` is a text) or of a variable
  that does not exist: the build stops. It is still true for a variable that
  does not exist (#35).
- `site.projects` is sorted by last push instead of last update, and is
  chosen among the 100 repositories pushed most recently, forks included,
  even when some of them are then left out. The order and the content of a
  projects page may change (#43).

### Fixed

- `jsonify` and `page.jsonld` write `<` as `\u003c`, so that a title with
  `</script>` no longer ends the block that holds the JSON (#30).
- `truncate` and `length` count characters instead of bytes: `"été"` has 3,
  and is no longer cut inside a letter. A negative length stops the build
  with a message instead of a crash (#31).
- `page.has_rss` and `page.rss_url` only announce the feeds that exist, and a
  tag page gets its own feed (#32).
- A file in the `static/` directory of the site now replaces the file of the
  theme that has the same path. It was the other way round (#27). The build
  stops, with a message, when a file of `static/` has the name of a directory
  of the output, or the reverse. As for pages, names that only differ by case
  count as the same.
- A page that has the address of a file that Verne writes, such as
  `content/llms.txt.md`, stops the build before the previous one is wiped.
- `verne server` answers an unknown address with the `404.html` page of the
  site, when there is one, instead of a plain text (#39).
- A `baseURL` without its trailing slash no longer gives broken addresses in
  the feeds and in `robots.txt`: the slash is added, also in
  `site.base_url`.
- Emphasis follows the rules of CommonMark: an underscore inside a word is
  text (`snake_case_name`), and nested or adjacent `*`, `**` and `***` are
  matched as expected (#18).
- The address of a link or an image can hold balanced parentheses, as many
  Wikipedia pages do: `[V](https://en.wikipedia.org/wiki/V_(lang))`. A title
  can also be written between parentheses, or on the next line (#19).
- The ids of headings keep the letters of every alphabet, and two headings of
  the same Markdown text never share one: the next ones get a `-1`, `-2`…
  suffix. Each use of `markdownify` is a text of its own. A heading without
  any letter or digit gets `section`. The first heading with a given ASCII id
  keeps it. Links to the other headings may have to be updated: `## Café` was
  `#caf` and is now `#café` (#20).
- The table of contents shows the text of a heading without its Markdown
  markers, and `## C#` keeps its last `#`.
- `page.plain`, and so the word count and the reading time, is the text that
  the page shows: it keeps the `_` and `*` that are text (`authorized_keys`),
  and leaves out the bars of tables, the rules, the markers of callouts, HTML
  tags, comments, styles and scripts. Word counts may change a little, as may
  what a theme builds from `page.plain`.
- The `plainify` filter only removes tags: a `<` that is part of the text
  (`a < b`) used to remove everything up to the next `>`. A tag that is never
  closed is kept as text, with a space after its `<`.
- An HTML comment, `<pre>`, `<script>`, `<style>` or `<textarea>` that starts
  a block goes on until it is closed, even after a blank line, and Markdown
  is read again from the next line. Inside a paragraph, a comment can hold a
  `>`, and the content of a script or a style is left as written.
- An entity in the address or the title of a link is no longer escaped twice:
  `[a](/x?a=1&amp;b=2)` used to lose the parameter `b`.
- A long text with many `[` that nothing closes is read at once: 20,000 of
  them used to take 8 seconds.
- An escaped `\<`, `\&` or `\"` is written as text: `\<b\>` used to open a
  real tag.
- The text of an image no longer shows Markdown markers in `alt` and in its
  caption.
- When `chroma` is found but does not run, the message gives its exit code
  or the signal that ended it, and the start of what it printed, instead of
  only advising to install it again (#36).
- A `chroma` that prints many errors no longer blocks the build for ever, and
  one that ends without reading its input no longer ends `verne` without a
  message.
- A GitHub request that fails, or whose answer cannot be used, no longer
  empties `site.projects`: the build uses the last good answer saved in
  `.cache/`, whatever its age, and prints a warning. It also warns when
  there is none (#28).
- The cache of remote requests is now under the site root instead of the
  current directory: `verne build DIR` finds it and `verne clean --all`
  removes it (#28).
- A GitHub repository without a description is now left out of
  `site.projects`, as intended: it used to be listed with `null` as its
  description. One without a language no longer has `null` as its tag.
- Texts that look like a number or a boolean are kept as written: `title:
  2026`, `locale: no` or a tag `1.10` used to be empty or altered. A decimal
  in `params` keeps its fraction in templates. A boolean in `params` stays a
  boolean there: quote it (`"Yes"`) to print it as written (#22).
- A YAML comment after a text with an apostrophe (`don't # note`) is no
  longer part of the text. A quote only protects a `#` or a `: ` when it
  starts the value: `Use "make # all" first` is now cut at the `#`, and the
  list item `- Say "note: hi"` is now a map, so put the whole text in quotes
  (`'Use "make # all" first'`).
- The build stops, with the line, on a YAML key that is not at the column of
  the others, such as one indented under a `key: value`. It used to be read
  as a key of the parent map. Lines indented with tabs no longer lose their
  first characters.
- `verne init` puts quotes around a title or a tagline such as `Yes` or
  `null`, which used to be read as something else than a text.
- The text of a YAML `|` or `>` block keeps its `#` and its empty lines. What
  followed a `#` used to be dropped as a comment.
- The line given for an error in the frontmatter is the one of the file. It
  was one too small.
- The `lastmod` key of a page is now read, for the sitemap, the feeds, the
  JSON-LD and `page.lastmod`, which always repeated `date`. The build stops
  when it is not a valid date (#24).
- A page without a date no longer gets a `<pubDate>` of year 0 in the feeds,
  nor a tag without dated pages one of 1970: the element is left out, as is
  `<lastBuildDate>` when no page listed in the feed has a `date` or a
  `lastmod` (#15).
- A date with an offset (`2026-01-02T10:00:00+02:00`) is converted to UTC in
  the sitemap, the feeds, the JSON-LD and the layouts of `format_date` that
  print a zone. Its local time used to be given as UTC (#25).
- A page without a date no longer aborts the build when its theme prints a
  month name. `format_date` returns an empty string for it, `{% if
  page.date %}` is false, and it no longer counts in the heatmap or in the
  first and last dates of the statistics, nor gives the JSON-LD a
  `0000-00-00` date (#13).
- List items can hold nested lists, paragraphs, code blocks and quotes, and
  a list starting at another number than 1 keeps it (#17).
- A wrapped line of a list item no longer has to be indented (#17).
- A line that starts with inline code in triple backticks is no longer read
  as the start of a code block.
- Inline code between several backticks (``` ``a`b`` ```) no longer keeps some
  of them. As in CommonMark, code that starts and ends with a space loses
  one space on each side, even between single backticks.
- YAML lists can start at the same column as their key. The list and every
  key after it used to be lost without an error. A list without a key now
  stops the build.
- The table of contents and `page.plain` now follow code blocks that start on
  the same line as a list marker, or that hold another kind of fence.
  Headings inside an HTML block, which the page shows as they are, are no
  longer listed.
- The summary of a page in the feeds no longer stops inside a list, a quote
  or an HTML container.
- Page addresses with non-ASCII characters are now percent-encoded in the
  sitemap, in `robots.txt` and in the links of the feeds. The `<guid>` of
  feed entries is not encoded, as before.
- An indented code fence no longer keeps its own indentation in the code.
- Quotes and HTML blocks can be indented by one to three spaces, as in
  CommonMark. Markdown inside such an HTML block is no longer rendered.
- A paragraph can start with an autolink (`<https://…>`).
- Verne builds again with current V (0.5.3 a79faa6). V no longer searches
  `modules/` directories, rejects sum types that contain themselves by
  value, and deprecates `os.execute`; 0.3.0 fails to compile there (#9).
- `verne server --open` no longer holds up the first page until the
  browser opener exits.
- `verne server` no longer dies or slows down after repeated edits. Each
  rebuild now runs in its own `verne build` process, so its memory is
  returned instead of piling up, and highlighting a code block no longer
  closes a descriptor that may belong to a browser connection. The rebuild
  message no longer gives the page count: `Rebuilt in 775ms`.
- The checksum files of a release can be checked with `-c` next to the
  downloaded binary: they used to look for it in a `bin/` directory.

## [0.3.0] - 2026-08-31

### Added

- `verne server` now watches the sources and hot-reloads the browser.
  `verne.yaml` and the `content/`, `themes/` and `static/` trees are
  polled every 400 ms; a change is debounced, rebuilt, and the open page
  refreshes itself through a small injected poller on `/__verne/reload`.
  Nothing about live reload reaches the built output — the script and the
  `no-store` header exist only in the dev server's responses.
- `verne server --no-watch` keeps the previous behaviour: build once,
  then serve the output byte-for-byte.

### Changed

- `verne help` and `verne <subcommand> --help` now read from a single
  command table, so a subcommand's one-line summary and its detailed page
  cannot drift apart. Every per-subcommand page opens with a `Usage:` line
  and a paragraph describing what the command actually does.
- Subcommand summaries now match the behaviour: `verne server` renders the
  site *and* serves it, `verne build` renders (assets, sitemap, RSS,
  `llms.txt`) rather than just "builds".
- A `verne server` rebuild renders into `<DIR>/.cache/rebuild/` and swaps
  it in only on success, so a broken template leaves the last good build
  being served instead of a half-wiped `public/`.

### Fixed

- `verne help init` no longer advertises `-r/--root` and `-c/--config`:
  `init` never accepted them.
- `verne help clean` described `-o` as replacing `cfg.output_dir`, an
  internal field no `verne.yaml` key can set; it now says `<DIR>/public`.
- `v.mod` still declared `0.1.0` after the 0.2.0 release; it now carries
  the same version as `meta.version`.

## [0.2.0] - 2026-05-11

### Added

- Native [llms.txt](https://llmstxt.org/) outputs alongside every HTML
  build:
  - `/llms.txt` — curated index conforming to the llms.txt standard
    (H1 site title, blockquote summary, one H2 per content section,
    bullets `[Title](url): description` pointing at the markdown twins).
  - `/llms-full.txt` — every included page's markdown concatenated and
    separated by horizontal rules, in the same canonical order as
    `llms.txt`.
  - `<page>.html.md` — a self-contained markdown twin written next to
    each `index.html`, matching the companion-file proposal from the
    spec.
- Per-page `llms` frontmatter knob:
  - `false` drops the page from every output.
  - `"optional"` files the page under a trailing `## Optional` H2 in
    `/llms.txt` (the spec-reserved bucket for URLs an LLM may skip
    for shorter context) and moves it to the tail of `/llms-full.txt`.
  - `true` (or omitted) is the default.
- Site-wide off-switch via `llms: { enabled: false }` in `verne.yaml`.
- `yaml.Value.as_bool()` helper, symmetric with `as_string` /
  `as_list` / `as_map`.

## [0.1.0] - 2026-05-05

Initial public release.

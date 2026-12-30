---
title: "Configuration"
description: "Every key that `verne.yaml` understands."
---

Verne loads `verne.yaml` (or `verne.yml`) from the project root. The
schema is small and validated at load time. Each documented key has a fixed
type and meaning; an unknown key is ignored, with a warning.

## Top-level keys

- **`title`** — *string.* Site title. Drives `<title>`, the header brand,
  and the RSS `<title>`.
- **`baseURL`** — *string.* Canonical site URL with its scheme. A missing
  trailing slash is added, also in `site.base_url`. Validated at load time;
  must be `http://` or `https://`, without `?` or `#`. The site
  must be served from the root of a domain: the build warns when the URL has
  a path, such as `https://example.org/project/`, because styles and links
  would be broken. It also warns when the key is missing.
- **`locale`** — *string, default `en`.* BCP 47 short or full form
  (`en`, `en-us`, `fr`). Drives the `<html lang>` and OG locale.
- **`theme`** — *string.* Theme directory name under `themes/`.
- **`enableRobotsTXT`** — *bool, default `true`.* Emit a `robots.txt`
  with `User-agent: *` / `Allow: /` and a `Sitemap:` line pointing at
  `<baseURL>sitemap.xml`. Set to `false` to skip the file (e.g. for a
  staging environment you want crawlers to ignore by other means).
- **`holdFuturePages`** — *bool, default `false`.* Leave out the pages whose
  `date` is in the future. A day alone, such as `2026-04-12`, starts at
  midnight UTC: write `2026-04-12T09:00:00+02:00` to choose the hour. Such a
  page only appears when the site is built again after its date: schedule a
  build if you count on it. Until then, a `summary:` entry that points to it
  is a dead link. `--drafts` includes these pages.
- **`frontmatter`** — *map, default `{}`.* Aliases for frontmatter keys.
  Today only `date` is honoured. It lets a site store the publish date
  under one of the listed keys instead of the default `date`:
  ```yaml
  frontmatter:
    date:
      - pubDatetime
      - publishDate
  ```
- **`edit_url`** — *string, default empty.* URL template with a `{path}`
  placeholder, substituted per page with its source path under
  `content/`. Powers the "Edit this page" link.
- **`permalinks`** — *map, default `{}`.* Per-section URL templates.
- **`taxonomies`** — *map, default `{}`.* Singular → plural map. When `tags`
  is among the plural values, auto-creates `/tags/<slug>/` index pages and
  per-term RSS feeds. Any other taxonomy is ignored, with a warning:
  ```yaml
  taxonomies:
    tag: tags
  ```
- **`summary`** — *list, default empty.* Explicit table of contents that
  drives the sidebar and the in-section `prev/next` chain.
- **`params`** — *map, default `{}`.* Free-form values exposed as
  `site.params.*`. Theme-specific extras (tagline, socials, UI strings,
  etc.) live here.
- **`llms`** — *map, default `{enabled: true}`.* Controls the
  [llmstxt.org](https://llmstxt.org/) outputs: `llms.txt` (curated
  index), `llms-full.txt` (concatenated bodies), and a per-page
  `<page>.html.md` markdown twin written next to each `index.html`. Set
  `enabled: false` to disable the whole feature site-wide. Per-page
  opt-out lives in frontmatter (`llms: false`).
- **`markup`**, **`outputs`**, **`security`** — *maps, default `{}`.*
  Reserved keys: parsed if present so a future Verne release can pick
  them up, but currently unused. Setting them today has no effect.

## `permalinks`

```yaml
permalinks:
  posts: "/posts/:slug/"
  guides: "/guides/:slug/"
```

Tokens: `:slug`, `:year`, `:month`, `:day`, `:section`, `:filename`. A
section without an explicit permalink defaults to `/<section>/<slug>/`.
With `:year`, `:month` or `:day`, every page of the section needs a date,
except its `_index.md`: the build stops on one that has none. It also stops
when two pages get the same address, whatever the case of its letters: keep
`:slug` or `:filename` in the pattern. The same goes for a page at the
address of a generated tag page, such as `/tags/` or `/tags/<slug>/`, or of
a file that Verne writes: `content/llms.txt.md` conflicts with `/llms.txt`.

## `summary`

The table of contents. Each entry is one of:

- `{title, url}` — a leaf link
- `{title, url, children: [...]}` — a parent link with nested entries
- `{header: "..."}` — a visual divider with no link

Nesting is bounded at 16 levels. URLs must be site-relative (`/foo/`),
in-page anchors (`#bar`), or explicit `http(s)://`. `javascript:` and
`data:` schemes are rejected at load time.

## `params`

Anything you put under `params:` is available to templates as
`site.params.*`. Common patterns:

```yaml
params:
  tagline: "A small place on the web."
  description: "Site-wide description for meta tags."
  recent_posts_limit: 5     # how many posts on the home (default 5)
  socials:
    github: "https://github.com/davlgd/Verne"
    mastodon: "https://hachyderm.io/@davlgd"
```

The theme decides what to display: most `params` are just typed values
exposed to your templates. Verne also reads some of them as texts, for the
JSON-LD, `llms.txt`, the projects and the footer links: `tagline`,
`description`, `handle`, `defaultOgImage`, `githubUser`, `projectsTopic`,
`author.name`, `author.url`, and the `rss`, `github`, `gitlab`, `bluesky`,
`x` and `linkedin` keys of `socials`. The build stops when one of these is a
list or a map, or when an address, a GitHub name or a topic is `true`. One
that is `false`, `no` or `off` counts as not set: quote it (`"No"`) if it is
a text.

`yes`, `no`, `on` and `off` are booleans in templates, like `true` and
`false`: quote them (`"Yes"`) to print them as written.

## `edit_url`

```yaml
edit_url: "https://github.com/me/repo/edit/main/content/{path}"
```

`{path}` is substituted with the page's source path under `content/`.
Compatible with GitHub, GitLab, Codeberg, Forgejo, sourcehut. The
template must contain the `{path}` placeholder; otherwise loading fails
loudly to prevent silently producing identical edit links on every page.

## Loading rules

1. Verne looks for `verne.yaml` first, falls back to `verne.yml`.
2. Errors include the file path and a useful message — no stack traces.
3. You can pass `-c FILE` to load any config file from anywhere; that
   file's parent directory becomes the project root.

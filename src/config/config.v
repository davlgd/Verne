// Module config loads the site configuration from a single YAML file at the
// project root. The schema is a small superset of common SSG keys: `title`,
// `base_url`, `theme`, `taxonomies`, `permalinks`, `params`, plus two
// book-shaped extras — `summary` (the explicit table of contents) and
// `edit_url` (a per-page edit-on-VCS link template). Unknown keys are ignored
// with a warning: the values meant for templates go under `params`.
module config

import os
import strings
import yaml

// Maximum nesting depth of `summary:`. Bounded to keep the recursive parser
// out of pathological stack growth on malformed input.
const max_summary_depth = 16

// Keys kept for later: accepted, without effect.
const reserved_keys = ['markup', 'outputs', 'security']

// The other keys that parse_config reads.
const known_keys = ['title', 'baseURL', 'locale', 'theme', 'enableRobotsTXT', 'holdFuturePages',
	'llms', 'frontmatter', 'permalinks', 'taxonomies', 'params', 'summary', 'edit_url']

// SummaryEntry is one row of the optional `summary:` list — the explicit,
// ordered table of contents that drives both the sidebar and the in-section
// prev/next chain. A book-shaped site declares one; a blog-shaped site does
// not (and falls back to date-based ordering).
//
// An entry may be:
//   - a leaf link        ({title, url})
//   - a parent link      ({title, url, children: [...]})
//   - a part header      ({header: "Part I"})  — no link, just a divider
pub struct SummaryEntry {
pub mut:
	title      string
	url        string
	is_header  bool
	children   []SummaryEntry
	chapter_no string // hierarchical number ("1", "1.2", "1.2.1"); empty for headers
}

pub struct Config {
pub mut:
	base_url        string
	locale          string
	title           string
	theme           string
	enable_robots   bool = true
	hold_future     bool // leave out the pages dated in the future
	include_drafts  bool // set by `--drafts`, which also includes the pages held back
	llms_enabled    bool = true // emit /llms.txt, /llms-full.txt and per-page .html.md twins
	frontmatter_map map[string][]string
	permalinks      map[string]string
	taxonomies      map[string]string
	markup          map[string]yaml.Value
	outputs         map[string][]string
	params          map[string]yaml.Value
	security        map[string]yaml.Value
	summary         []SummaryEntry
	edit_url        string   // template URL with `{path}` placeholder, or empty
	source_path     string   // resolved path to the loaded config file
	root            string   // project root directory
	output_dir      string   // override for ${root}/public; empty = default
	warnings        []string // for the author, printed by the CLI
}

// load reads `verne.yaml` (or `.yml`) from `root` and returns the parsed
// config.
pub fn load(root string) !Config {
	candidates := ['verne.yaml', 'verne.yml']
	mut path := ''
	for c in candidates {
		p := os.join_path(root, c)
		if os.exists(p) {
			path = p
			break
		}
	}
	if path == '' {
		return error('config: no verne.yaml found in `${root}`')
	}
	raw := os.read_file(path)!
	doc := yaml.parse(raw) or { return error('config: ${err} (${path})') }
	return parse_config(doc, path, root)!
}

// load_file reads the given YAML file as the site config. The project root
// is taken from `dirname(path)`.
pub fn load_file(path string) !Config {
	if !os.exists(path) {
		return error('config: file not found `${path}`')
	}
	root := os.dir(os.real_path(path))
	raw := os.read_file(path)!
	doc := yaml.parse(raw) or { return error('config: ${err} (${path})') }
	return parse_config(doc, path, root)!
}

fn parse_config(doc map[string]yaml.Value, path string, root string) !Config {
	mut cfg := Config{
		source_path: path
		root:        root
	}
	file := os.file_name(path)
	for key in doc.keys().filter(it !in known_keys && it !in reserved_keys) {
		cfg.warnings << '${file}: unknown key `${key}`, ' + if known := closest_key(key) {
			'did you mean `${known}`?'
		} else {
			'ignored (values for the theme go under `params:`)'
		}
	}
	for key, example in {
		'frontmatter': 'date: [pubDatetime]'
		'llms':        'enabled: false'
		'params':      'tagline: Hello'
		'permalinks':  'posts: /:slug/'
		'taxonomies':  'tag: tags'
	} {
		v := doc[key] or { continue }
		if v !is map[string]yaml.Value && v.text_or('-') != '' {
			return error('config: `${key}` must be a map, such as `${example}` (${path})')
		}
	}
	for key, used in {
		'frontmatter': 'date'
		'llms':        'enabled'
	} {
		m := (doc[key] or { continue }).as_map() or { continue }
		for k in m.keys().filter(it != used) {
			cfg.warnings << '${file}: unknown key `${key}.${k}`, only `${key}.${used}` is used'
		}
	}
	if v := doc['baseURL'] {
		raw := v.setting() or { return error('config: `baseURL` ${err} (${path})') }
		if raw != '' {
			cfg.base_url = clean_base_url(raw) or { return error('config: ${err} (${path})') }
		}
	}
	if v := doc['locale'] {
		cfg.locale = v.text() or { return error('config: `locale` ${err} (${path})') }
	}
	if v := doc['title'] {
		cfg.title = v.text() or { return error('config: `title` ${err} (${path})') }
	}
	if v := doc['theme'] {
		cfg.theme = v.text() or { return error('config: `theme` ${err} (${path})') }
	}
	if v := doc['enableRobotsTXT'] {
		cfg.enable_robots = bool_of(v)
	}
	if v := doc['holdFuturePages'] {
		// A page published too early cannot be taken back: refuse a doubtful value.
		cfg.hold_future = v.as_bool() or {
			return error('config: `holdFuturePages` must be true or false (${path})')
		}
	}
	if v := doc['llms'] {
		if m := v.as_map() {
			if e := m['enabled'] {
				cfg.llms_enabled = bool_of(e)
			}
		}
	}
	if v := doc['frontmatter'] {
		if m := v.as_map() {
			for k, lv in m {
				if list := lv.as_list() {
					mut names := []string{cap: list.len}
					for el in list {
						names << el.text() or {
							return error('config: `frontmatter.${k}` ${err} (${path})')
						}
					}
					cfg.frontmatter_map[k] = names
				} else if k == 'date' && lv.text_or('-') != '' {
					return error('config: `frontmatter.date` must be a list, such as `[pubDatetime]` (${path})')
				}
			}
		}
	}
	if v := doc['permalinks'] {
		if m := v.as_map() {
			for k, lv in m {
				pattern := lv.setting() or {
					return error('config: `permalinks.${k}` ${err} (${path})')
				}
				if pattern != '' {
					cfg.permalinks[k] = pattern
				}
			}
		}
	}
	if v := doc['taxonomies'] {
		if m := v.as_map() {
			for k, lv in m {
				cfg.taxonomies[k] = lv.setting() or {
					return error('config: `taxonomies.${k}` ${err} (${path})')
				}
				if cfg.taxonomies[k] !in ['', 'tags'] {
					cfg.warnings << '${file}: the taxonomy `${k}: ${lv.text_or('')}` is ignored, only `tag: tags` is supported'
				}
			}
		}
	}
	if v := doc['markup'] {
		if m := v.as_map() {
			cfg.markup = m.clone()
		}
	}
	if v := doc['outputs'] {
		if m := v.as_map() {
			for k, lv in m {
				if list := lv.as_list() {
					mut names := []string{cap: list.len}
					for el in list {
						names << el.text_or('')
					}
					cfg.outputs[k] = names
				}
			}
		}
	}
	if v := doc['params'] {
		if m := v.as_map() {
			cfg.params = m.clone()
			check_params(m) or { return error('config: `params.${err} (${path})') }
		}
	}
	if v := doc['security'] {
		if m := v.as_map() {
			cfg.security = m.clone()
		}
	}
	if v := doc['summary'] {
		list := v.as_list() or { return error('config: `summary` must be a list (${path})') }
		cfg.summary = parse_summary(list, 0) or { return error('config: ${err} (${path})') }
		cfg.warnings << summary_warnings(list, file)
		number_summary(mut cfg.summary, '')
	}
	if v := doc['edit_url'] {
		raw := v.setting() or { return error('config: `edit_url` ${err} (${path})') }
		if raw != '' {
			validate_url_scheme(raw, 'edit_url') or { return error('config: ${err} (${path})') }
			if !raw.contains('{path}') {
				return error('config: `edit_url` must contain the `{path}` placeholder (${path})')
			}
			cfg.edit_url = raw
		}
	}
	return cfg
}

// check_params refuses what is not a text in the params that Verne reads itself,
// for the JSON-LD, llms.txt, the projects and the footer links. The others are
// for the theme only.
fn check_params(params map[string]yaml.Value) ! {
	for key in ['tagline', 'description', 'handle'] {
		if v := params[key] {
			v.text() or { return error('${key}` ${err}') }
		}
	}
	for key in ['defaultOgImage', 'githubUser', 'projectsTopic'] {
		if v := params[key] {
			v.setting() or { return error('${key}` ${err}') }
		}
	}
	if author := params['author'] {
		fields := author.as_map() or { map[string]yaml.Value{} }
		if v := fields['name'] {
			v.text() or { return error('author.name` ${err}') }
		}
		if v := fields['url'] {
			v.setting() or { return error('author.url` ${err}') }
		}
	}
	if socials := params['socials'] {
		links := socials.as_map() or { return }
		for key in ['rss', 'github', 'gitlab', 'bluesky', 'x', 'linkedin'] {
			if v := links[key] {
				v.setting() or { return error('socials.${key}` ${err}') }
			}
		}
	}
}

// closest_key returns the known key that `key` probably stands for.
fn closest_key(key string) ?string {
	plain := fn (s string) string {
		return s.to_lower().replace_each(['_', '', '-', ''])
	}
	for known in known_keys {
		// A single difference, or a few in a long name, is a typo: `taxonomy` is three
		// away from `taxonomies`. Between short names, two differences make another
		// word: `parts` is not `params`.
		allowed := if known.len < 8 {
			1
		} else if known.len < 10 {
			2
		} else {
			3
		}
		if strings.levenshtein_distance(plain(key), plain(known)) <= allowed
			|| (key.len > 5 && plain(known).starts_with(plain(key))) {
			return known
		}
	}
	return none
}

// base_url_warning tells why the addresses of the site will not work, if so. The
// caller asks once `--base-url` had its say.
pub fn (c &Config) base_url_warning() ?string {
	if c.base_url == '' {
		return '`baseURL` is not set: the sitemap, the feeds and `absurl` need it to write full addresses'
	}
	path := c.base_url.all_after('://').all_after_first('/').trim('/')
	if path != '' {
		return '`baseURL` has a path (`/${path}/`): Verne only supports sites at the root of a domain, so styles and links will be broken'
	}
	return none
}

// number_summary walks a parsed summary and assigns hierarchical chapter
// numbers (`1`, `1.1`, `2`, `2.1.1`). At the top level, leaves that appear
// before the first header are treated as front-matter (Welcome / Title
// page) and get no number; numbering starts at the first chapter under the
// first Part. Children are scoped to their parent's number. Sub-levels do
// not have the front-matter exception — they always start at 1.
fn number_summary(mut entries []SummaryEntry, prefix string) {
	mut idx := 0
	mut started := prefix != '' // sub-levels start counting immediately
	for mut e in entries {
		if e.is_header {
			started = true
			continue
		}
		if !started {
			if e.children.len > 0 {
				number_summary(mut e.children, '')
			}
			continue
		}
		idx++
		e.chapter_no = if prefix == '' { '${idx}' } else { '${prefix}.${idx}' }
		if e.children.len > 0 {
			number_summary(mut e.children, e.chapter_no)
		}
	}
}

fn parse_summary(list []yaml.Value, depth int) ![]SummaryEntry {
	if depth > max_summary_depth {
		return error('summary: nesting too deep (>${max_summary_depth} levels)')
	}
	mut out := []SummaryEntry{cap: list.len}
	for item in list {
		m := item.as_map() or { continue }
		// `header: "…"` rows are visual dividers — no URL, no children.
		// An empty title is allowed and means "anonymous group": themes
		// can render the group without a visible label or toggle.
		if h := m['header'] {
			out << SummaryEntry{
				title:     h.text() or { return error('summary: `header` ${err}') }
				is_header: true
			}
			continue
		}
		mut entry := SummaryEntry{}
		if t := m['title'] {
			entry.title = t.text() or { return error('summary: `title` ${err}') }
		}
		if u := m['url'] {
			entry.url = u.setting() or { return error('summary: `url` ${err}') }
		}
		// URL scheme validation must propagate — silently skipping a
		// `javascript:` row would hide an XSS misconfiguration from the
		// author at build time.
		if entry.url != '' {
			validate_url_scheme(entry.url, 'summary url')!
		}
		if c := m['children'] {
			if children_list := c.as_list() {
				entry.children = parse_summary(children_list, depth + 1)!
			}
		}
		if entry.url == '' && entry.children.len == 0 {
			continue
		}
		out << entry
	}
	return out
}

// summary_warnings reports the unknown keys of the entries. It comes after
// parse_summary, which bounds their depth.
fn summary_warnings(list []yaml.Value, file string) []string {
	mut out := []string{}
	for item in list {
		m := item.as_map() or { continue }
		// parse_summary reads nothing else in a header, not even its children.
		if 'header' in m {
			for key in m.keys().filter(it != 'header') {
				out << '${file}: `${key}` is ignored next to `header` in `summary`'
			}
			continue
		}
		for key in m.keys().filter(it !in ['title', 'url', 'children']) {
			out << '${file}: unknown key `${key}` in `summary`, only `title`, `url`, `children` and `header` are used'
		}
		if children := (m['children'] or { continue }).as_list() {
			out << summary_warnings(children, file)
		}
	}
	return out
}

// clean_base_url returns `baseURL` with the trailing slash that every use of it
// expects. It enforces that `baseURL` is an explicit http(s):// URL —
// the value ends up concatenated into RSS `<link>` elements, JSON-LD `url`
// fields, sitemap entries, and `<a href>` attributes. A `javascript:` or
// site-relative value would yield broken or hostile output. Compares the
// scheme case-insensitively and requires at least one authority byte after
// it; rejects ASCII bytes that break HTML attribute contexts, and the `?` or `#`
// after which nothing can be appended.
pub fn clean_base_url(url string) !string {
	lower := url.to_lower()
	scheme_len := if lower.starts_with('https://') {
		8
	} else if lower.starts_with('http://') {
		7
	} else {
		0
	}
	if scheme_len == 0 {
		return error('baseURL: refusing `${url}` — must start with http:// or https://')
	}
	if url.len <= scheme_len || url[scheme_len] == `/` {
		return error('baseURL: refusing `${url}` — missing authority after scheme')
	}
	for i, c in url {
		if c < 0x20 || c in [`"`, `'`, `<`, `>`, `\``, ` `, `?`, `#`] {
			return error('baseURL: refusing `${url}` — invalid character at byte offset ${i}')
		}
	}
	return url.trim_right('/') + '/'
}

// validate_url_scheme rejects pseudo-schemes that turn an `<a href>` into a
// JavaScript or data-URL XSS vector. The allowlist matches what a static
// site reasonably needs: site-relative paths (`/foo/`), in-page anchors
// (`#bar`), and explicit http(s) URLs.
fn validate_url_scheme(url string, field string) ! {
	if url.starts_with('/') || url.starts_with('#') {
		return
	}
	if url.starts_with('http://') || url.starts_with('https://') {
		return
	}
	return error('${field}: refusing URL with unsupported scheme `${url}` (allow http(s):// or relative paths)')
}

fn bool_of(v yaml.Value) bool {
	return match v {
		yaml.Boolean { v.value }
		string { v.to_lower() == 'true' || v == '1' }
		i64 { v != 0 }
		else { false }
	}
}

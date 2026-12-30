// Module content models a page: a Markdown file with optional YAML
// frontmatter, anchored to a section. The exposure as a template.Object
// lives in template_adapter.v.
module content

import os
import time
import frontmatter
import highlight
import mdrender
import yaml

@[heap]
pub struct Page {
pub mut:
	title           string
	description     string
	date            time.Time
	last_mod        time.Time
	section         string
	source_path     string
	rel_url         string
	rel_permalink   string
	permalink       string
	body_md         string
	body_html       string
	plain           string
	word_count      int
	reading_time    int
	tags            []string
	is_home         bool
	is_section      bool
	draft           bool
	llms_excluded   bool // page opts out of llms.txt outputs via `llms: false`
	llms_optional   bool // page is listed under `## Optional` in llms.txt via `llms: optional`
	params          map[string]yaml.Value
	base_filename   string
	layout          string
	prev_in_section &Page = unsafe { nil }
	next_in_section &Page = unsafe { nil }
	toc             string
	pages_in        []&Page
	base_url_abs    string
	jsonld_html     string // precomputed JSON-LD <script> body, empty when N/A
	rss_url         string // address of the feed written for this page, empty without one
	edit_url        string // resolved cfg.edit_url with {path} substituted, empty when unset
	chapter_no      string // hierarchical number from cfg.summary, empty if not in summary
}

// has_date reports whether the page sets a publication date.
pub fn (p &Page) has_date() bool {
	return p.date.month > 0
}

// has_last_mod reports whether the page sets a modification or publication date.
pub fn (p &Page) has_last_mod() bool {
	return p.last_mod.month > 0
}

// load_page reads a Markdown file from disk, parses its YAML frontmatter,
// renders the body to HTML, and returns the populated Page. Its code blocks are
// queued in `batch`: `body_html` is complete once `highlight.fill` has run on it.
pub fn load_page(root string, abs_path string, section string, frontmatter_date_keys []string, base_url string, batch &highlight.Batch) !&Page {
	// Every field, the table of contents and the llms output derive from this.
	raw := os.read_file(abs_path)!.replace('\x00', '\uFFFD')
	doc := frontmatter.parse(raw) or { return error('${abs_path}: ${err}') }
	mut p := &Page{
		section:     section
		source_path: abs_path
		body_md:     doc.body
		params:      doc.meta.clone()
	}
	rel := abs_path.trim_string_left(root).trim_left('/').trim_string_left('content/')
	base := os.file_name(abs_path)
	p.base_filename = base.trim_string_right('.md')
	for k, v in doc.meta {
		match k {
			'title' {
				p.title = v.text() or { return error('${abs_path}: `title` ${err}') }
			}
			'description' {
				p.description = v.text() or { return error('${abs_path}: `description` ${err}') }
			}
			'draft' {
				p.draft = v.as_bool() or {
					if v.text_or('-') != '' {
						return error('${abs_path}: `draft` must be true or false')
					}
					false
				}
			}
			'layout' {
				p.layout = v.text() or { return error('${abs_path}: `layout` ${err}') }
			}
			'tags' {
				if list := v.as_list() {
					for el in list {
						tag := scalar_text(el) or {
							return error('${abs_path}: a tag must be a text, not a list or a map')
						}
						if tag == '' {
							return error('${abs_path}: a tag is empty: remove it, or put it in quotes if it is a text such as "null" or "#1"')
						}
						p.tags << tag
					}
				} else if v.text_or('-') != '' {
					return error('${abs_path}: `tags` must be a list, such as `[go, web]`')
				}
			}
			'ogImage' {
				v.setting() or { return error('${abs_path}: `ogImage` ${err}') }
			}
			'llms' {
				// `llms: false` opts the page out of llms.txt outputs.
				// `llms: optional` files it under the spec-reserved
				// `## Optional` H2 in /llms.txt (URLs an LLM may skip
				// for a shorter context).
				// `llms: true` (and any other value) leaves it included.
				if b := v.as_bool() {
					if !b {
						p.llms_excluded = true
					}
				} else if s := v.as_string() {
					if s == 'optional' {
						p.llms_optional = true
					}
				}
			}
			else {}
		}
	}
	mut date_keys := frontmatter_date_keys.clone()
	date_keys << 'date'
	p.date = first_date(doc.meta, date_keys) or { return error('${abs_path}: ${err}') }
	p.last_mod = first_date(doc.meta, ['lastmod']) or { return error('${abs_path}: ${err}') }
	// A `lastmod` without a time is midnight, which can precede the publication.
	if !p.has_last_mod() || (p.has_date() && p.last_mod.unix() < p.date.unix()) {
		p.last_mod = p.date
	}
	rendered := mdrender.render_document(p.body_md, mdrender.Options{ batch: batch })
	p.body_html = rendered.html
	p.toc = rendered.toc
	p.base_url_abs = base_url
	p.plain = rendered.plain
	p.word_count = mdrender.word_count(p.plain)
	p.reading_time = mdrender.reading_time(p.word_count)
	p.is_section = base == '_index.md'
	p.rel_url = rel
	return p
}

// first_date returns the date held by the first of `keys` that has a value, or
// the zero time when none has one.
fn first_date(meta map[string]yaml.Value, keys []string) !time.Time {
	for key in keys {
		v := meta[key] or { continue }
		text := scalar_text(v) or { return error('`${key}` must be a date, such as 2026-04-12') }
		if text == '' {
			continue
		}
		return parse_iso(text) or {
			error('`${key}: ${text}` is not a valid date; write it as 2026-04-12 or 2026-04-12T10:00:00Z')
		}
	}
	return time.Time{}
}

fn scalar_text(v yaml.Value) ?string {
	if v is []yaml.Value || v is map[string]yaml.Value {
		return none
	}
	return v.text_or('').trim_space()
}

fn parse_iso(s string) ?time.Time {
	if t := time.parse_iso8601(s) {
		return t
	}
	if t := time.parse_format(s, 'YYYY-MM-DD') {
		return t
	}
	return none
}

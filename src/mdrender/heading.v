// Headings, their ids and the table of contents.
module mdrender

import encoding.utf8
import strings

// Outline gathers what a document holds besides its HTML, whatever the lists and
// the quotes that hold it.
@[heap]
struct Outline {
mut:
	slugs   []string // of each heading, in the order of the document
	entries []OutlineEntry
	texts   []string // text of each block, without markup
}

struct OutlineEntry {
	heading int // index in the document
	text    string
}

// Where the id of a heading goes, until all the headings are known. The source holds no
// NUL, so it cannot forge one.
const id_open = '\x00id:'
const id_close = '\x00'

fn (mut r Renderer) heading(line string, level int) {
	body := heading_text(line)
	text := inline_text(body)
	heading := r.outline.slugs.len
	r.outline.slugs << slugify_heading(body)
	id := '${id_open}${heading}${id_close}'
	r.outline.add_text(text)
	// The table of contents holds the sections of the page, not those it quotes.
	if level == 2 && !r.quoted && text != '' {
		r.outline.entries << OutlineEntry{
			heading: heading
			text:    text
		}
	}
	r.out.write_string('<h${level} id="${id}">')
	r.out.write_string(render_inline(body, r.opts))
	r.out.write_string('<a class="anchor mono" href="#${id}" aria-label="Permalink to ')
	r.out.write_string(escape_attr(text))
	r.out.write_string('"><span aria-hidden="true">#</span></a></h${level}>\n')
}

// heading_text removes the `#` that open the heading, and those that close it.
fn heading_text(line string) string {
	text := line.trim_left(' ').trim_left('#').trim(' \t')
	open := text.trim_right('#')
	return if open == '' || open[open.len - 1] in [` `, `\t`] {
		open.trim_right(' \t')
	} else {
		text
	}
}

fn (mut o Outline) add_text(text string) {
	for line in text.split_into_lines() {
		if line.trim_space() != '' {
			o.texts << line.trim_space()
		}
	}
}

// ids returns the id of each heading: its slug, then `slug-1` and so on when the
// document already has it. The numbers are given once all the slugs are known: a
// repeated `Step` must not take `step-1` from the heading `Step 1`.
fn (o &Outline) ids() []string {
	mut reserved := map[string]bool{}
	for slug in o.slugs {
		reserved[slug] = true
	}
	mut used := map[string]bool{}
	mut repeats := map[string]int{} // last number given to each repeated id
	mut ids := []string{cap: o.slugs.len}
	for slug in o.slugs {
		base := if slug == '' { 'section' } else { slug }
		mut id := base
		for used[id] || (id != slug && reserved[id]) {
			repeats[base]++
			id = '${base}-${repeats[base]}'
		}
		used[id] = true
		ids << id
	}
	return ids
}

// fill_ids replaces the marks left by `heading`.
fn fill_ids(html string, ids []string) string {
	parts := html.split(id_open)
	mut out := strings.new_builder(html.len)
	out.write_string(parts[0])
	for part in parts[1..] {
		n, rest := part.split_once(id_close) or { continue }
		out.write_string(ids[n.int()])
		out.write_string(rest)
	}
	return out.str()
}

// slugify_heading turns `Foo Bar 2!` into `foo-bar-2`. Anchors are public: a change
// here breaks the links to the pages already published.
fn slugify_heading(s string) string {
	mut out := strings.new_builder(s.len)
	mut dash := false
	mut in_word := false
	for r in s.runes().map(it.to_lower()) {
		if r in [` `, `-`, `_`, `\t`] {
			dash = out.len > 0
			in_word = false
			continue
		}
		// Many alphabets write some of their vowels as marks after a letter.
		in_word = utf8.is_letter(r) || utf8.is_number(r) || (in_word && is_mark(r))
		if in_word {
			if dash {
				out.write_u8(`-`)
				dash = false
			}
			out.write_rune(r)
		}
	}
	return out.str()
}

// is_mark covers the accents, and what the blocks of the scripts from Hebrew to
// Khmer hold besides letters, digits and punctuation.
fn is_mark(r rune) bool {
	return (r >= 0x300 && r <= 0x36f) || r in [rune(0x3099), 0x309a]
		|| (((r >= 0x590 && r <= 0x1cff) || (r >= 0xa800 && r <= 0xabff))
			&& !utf8.is_rune_global_punct(r))
}

fn (o &Outline) table_of_contents(ids []string) string {
	if o.entries.len == 0 {
		return ''
	}
	mut out := strings.new_builder(256)
	out.write_string('<nav id="TableOfContents">\n  <ul>\n')
	for entry in o.entries {
		out.write_string('    <li><a href="#${ids[entry.heading]}">${escape_html(entry.text)}</a></li>\n')
	}
	out.write_string('  </ul>\n</nav>')
	return out.str()
}

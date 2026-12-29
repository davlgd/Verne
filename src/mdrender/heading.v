// Headings, their ids and the table of contents.
module mdrender

import encoding.utf8
import strings

// Outline gathers what a document holds besides its HTML, whatever the lists and
// the quotes that hold it.
@[heap]
struct Outline {
mut:
	ids      map[string]bool
	reserved map[string]bool // ids that a heading further down may need
	repeats  map[string]int  // last number given to each repeated id
	entries  []OutlineEntry
	texts    []string // text of each block, without markup
}

struct OutlineEntry {
	id   string
	text string
}

fn (mut r Renderer) heading(line string, level int) {
	body := heading_text(line)
	text := inline_text(body)
	id := r.outline.unique_id(body)
	r.outline.add_text(text)
	// The table of contents holds the sections of the page, not those it quotes.
	if level == 2 && !r.quoted && text != '' {
		r.outline.entries << OutlineEntry{
			id:   id
			text: text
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

// reserve_ids reads the headings ahead: a repeated `Step` must not take `step-1`
// from the heading `Step 1`.
fn (mut o Outline) reserve_ids(src string) {
	// Quotes lose their markers: only their code and their headings matter here.
	lines := src.split_into_lines().map(if quoted_text(it) == none {
		it
	} else {
		it.trim_left(' >')
	})
	mut state := BlockTracker{}
	for i, line in lines {
		state = state.next(lines, i)
		text := after_markers(line).trim_left(' \t>')
		// `# step 1` can be a comment in some code.
		if state.open.fence == '' && text.starts_with('#') {
			o.reserved[slugify_heading(heading_text(text))] = true
		}
	}
}

// unique_id returns the id of a heading: its slug, then `slug-1` and so on when
// the document already has it.
fn (mut o Outline) unique_id(heading string) string {
	slug := slugify_heading(heading)
	base := if slug == '' { 'section' } else { slug }
	mut id := base
	for o.ids[id] || (id != slug && o.reserved[id]) {
		o.repeats[base]++
		id = '${base}-${o.repeats[base]}'
	}
	o.ids[id] = true
	return id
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

fn (o &Outline) table_of_contents() string {
	if o.entries.len == 0 {
		return ''
	}
	mut out := strings.new_builder(256)
	out.write_string('<nav id="TableOfContents">\n  <ul>\n')
	for entry in o.entries {
		out.write_string('    <li><a href="#${entry.id}">${escape_html(entry.text)}</a></li>\n')
	}
	out.write_string('  </ul>\n</nav>')
	return out.str()
}

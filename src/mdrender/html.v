// Raw HTML: the blocks and the tags that a page holds, and the text in them.
module mdrender

import encoding.html
import strings

fn is_html_block_start(line string) bool {
	if line.len < 2 {
		return false
	}
	if line[0] != `<` || autolink_end(line, 0) != none {
		return false
	}
	c := line[1]
	if c == `/` || (c >= `a` && c <= `z`) || (c >= `A` && c <= `Z`) || c == `!` {
		return true
	}
	return false
}

// block_tags are the elements that start an HTML block even after a margin or a
// list marker, and that an unindented line cannot add to a list item. Unlike in
// CommonMark, only those of closing_marker end a paragraph. The others, such as `<kbd>`, can be
// part of a text.
const block_tags = ['address', 'article', 'aside', 'blockquote', 'body', 'center', 'dd', 'details',
	'dialog', 'div', 'dl', 'dt', 'fieldset', 'figcaption', 'figure', 'footer', 'form', 'h1', 'h2',
	'h3', 'h4', 'h5', 'h6', 'header', 'hr', 'iframe', 'legend', 'li', 'main', 'menu', 'nav', 'ol',
	'p', 'pre', 'script', 'section', 'style', 'summary', 'table', 'tbody', 'td', 'textarea', 'tfoot',
	'th', 'thead', 'tr', 'ul']

fn starts_block_tag(line string) bool {
	if line.starts_with('<!') {
		return true
	}
	return line.starts_with('<') && tag_name(line, 0) in block_tags
}

// tag_name returns the name of the tag that starts at `start`, in lower case.
fn tag_name(src string, start int) string {
	mut begin := start + 1
	if begin < src.len && src[begin] == `/` {
		begin++
	}
	mut end := begin
	// `<form-field>` is a custom element, not a form.
	for end < src.len && src[end] !in [` `, `\t`, `\n`, `>`, `/`] {
		end++
	}
	return src[begin..end].to_lower()
}

// closing_marker returns what ends the HTML block that starts on `line`, for those
// that can hold blank lines, and '' for the others, which a blank line ends.
fn closing_marker(line string) string {
	if line.starts_with('<!--') {
		return '-->'
	}
	name := if line.starts_with('<') && !line.starts_with('</') { tag_name(line, 0) } else { '' }
	return if name in ['pre', 'script', 'style', 'textarea'] { '</${name}' } else { '' }
}

// separates_words tells whether the text on both sides of a tag shows apart:
// `<li>one</li><li>two</li>` are two words.
fn separates_words(name string) bool {
	return name == 'br' || (name in block_tags && name !in ['script', 'style'])
}

fn (mut r Renderer) html_block(lines []string, start int) int {
	closing := closing_marker(strip_margin(lines[start]))
	mut i := start
	for i < lines.len {
		if closing == '' && lines[i].trim_space() == '' {
			break
		}
		r.out.write_string(lines[i])
		r.out.write_string('\n')
		i++
		if closing != '' && index_of(lines[i - 1], 0, closing) != none {
			break
		}
	}
	r.outline.add_text(html_block_text(lines[start..i].join('\n')))
	return i
}

// html_block_text returns the text that a reader sees: neither the tags, nor the
// comments, the styles and the scripts.
fn html_block_text(src string) string {
	mut out := strings.new_builder(src.len)
	mut i := 0
	for i < src.len {
		next := if i + 1 < src.len { src[i + 1] } else { ` ` }
		if src[i] != `<` || !(next.is_letter() || next in [`/`, `!`, `?`]) {
			out.write_u8(src[i])
			i++
			continue
		}
		if has_at(src, i, '<!--') {
			i = skip_past(src, i, '-->')
			continue
		}
		name := tag_name(src, i)
		if name in ['script', 'style'] && next != `/` {
			i = skip_past(src, i, '</${name}')
		}
		if separates_words(name) {
			out.write_u8(` `)
		}
		mut quote := u8(0) // an attribute can hold a `>`
		for i < src.len && (quote != 0 || src[i] != `>`) {
			if src[i] == quote {
				quote = 0
			} else if quote == 0 && opens_attribute(src, i) {
				quote = src[i]
			}
			i++
		}
		i++
	}
	return html.unescape(out.str(), all: true)
}

// skip_past returns the index that follows the first `text` after `start`, or the
// end of `src`.
fn skip_past(src string, start int, text string) int {
	i := index_of(src, start, text) or { return src.len }
	return i + text.len
}

// index_of finds `text`, in lower case, in `src`, in any case.
fn index_of(src string, start int, text string) ?int {
	for i in start .. src.len - text.len + 1 {
		if has_at(src, i, text) {
			return i
		}
	}
	return none
}

// RawHtml finds where the tags, the comments, the styles and the scripts of a text
// end. It remembers from where the markers are missing, so that they are not
// searched again from each tag.
struct RawHtml {
mut:
	missing map[string]int // marker: first index known to have none after it
}

// end returns the index of the last character of the HTML that starts at `start`,
// or none when the `<` is text.
fn (mut r RawHtml) end(src string, start int) ?int {
	tag := html_tag_end(src, start)
	name := if tag != none && src[start + 1] != `/` { tag_name(src, start) } else { '' }
	marker := if has_at(src, start, '<!--') {
		'-->'
	} else if name in ['script', 'style'] {
		'</${name}'
	} else {
		return tag
	}
	// The brackets are matched ahead of the text: a marker missing further down can
	// still be there for a tag that comes before.
	if start < r.missing[marker] or { src.len } {
		if i := index_of(src, start, marker) {
			// As in HTML, spaces can precede the `>`: `</script >`.
			if end := src.index_after('>', i) {
				return end
			}
		}
		r.missing[marker] = start
	}
	return if marker == '-->' { none } else { tag }
}

fn lower(c u8) u8 {
	return if c >= `A` && c <= `Z` { c + 32 } else { c }
}

fn has_at(src string, start int, text string) bool {
	if start + text.len > src.len {
		return false
	}
	for i in 0 .. text.len {
		if lower(src[start + i]) != text[i] {
			return false
		}
	}
	return true
}

// opens_attribute tells whether the character at `i`, in a tag, is the quote that
// opens the value of an attribute.
fn opens_attribute(s string, i int) bool {
	if s[i] !in [`"`, `'`] {
		return false
	}
	mut before := i - 1
	for s[before] in [` `, `\t`, `\n`] {
		before--
	}
	return s[before] == `=`
}

// A tag with more attributes is text. Without a limit, each `<` could be read to the
// end of the line.
const max_attributes = 100

// html_tag_end returns the index of the `>` of a tag, or none when the `<` is text.
// The value of an attribute can hold others.
fn html_tag_end(s string, start int) ?int {
	if start + 1 >= s.len {
		return none
	}
	c := s[start + 1]
	is_tag_start := c == `/` || c == `!` || c == `?` || (c >= `a` && c <= `z`) || (c >= `A` && c <= `Z`)
	if !is_tag_start {
		return none
	}
	mut quote := u8(0)
	mut attributes := 0
	for i in start + 1 .. s.len {
		if s[i] == `\n` || (s[i] == `<` && quote == 0) {
			break
		}
		if s[i] == `>` && quote == 0 {
			return i
		}
		if s[i] == quote {
			quote = 0
		} else if quote == 0 && opens_attribute(s, i) {
			quote = s[i]
			attributes++
			if attributes > max_attributes {
				break
			}
		}
	}
	return none
}

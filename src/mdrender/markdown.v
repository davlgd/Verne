// Module markdown converts a Markdown subset to HTML. The subset is sized to
// the labs site and is broadly CommonMark-conformant for the constructs it
// supports:
//
//   block: ATX headings (#..######), paragraphs, fenced code (```lang),
//          unordered lists (- / *), ordered lists (1.), blockquotes (>),
//          horizontal rules (---/***/___), raw HTML blocks, GFM tables
//   inline: emphasis (* / _), strong (** / __), strikethrough (~~), code
//           (`...`), links, images, autolinks (<http://...>), hard line breaks ("  \n"),
//           HTML pass-through
//
// Output is a string of HTML. By default each code fence is highlighted at
// once through the highlight module. With `Options.batch` set, fences are only
// queued and the output holds marks: it is incomplete until the caller has
// passed it to `highlight.fill`.
//
// Limits:
//   - no setext headings (=== / ---)
//   - no reference-style links
//   - no indented code blocks
//   - a blank line between two items does not wrap them in `<p>`; one between
//     two blocks of the same item does
module mdrender

import encoding.html
import strings
import highlight

pub struct Options {
pub:
	base_url string
	// When set, code blocks are queued here and the output holds marks for
	// `highlight.fill` to replace; otherwise each one is highlighted at once.
	batch &highlight.Batch = unsafe { nil }
}

// render converts a CommonMark source into HTML, honouring the supplied
// options (heading anchors, code highlighting, base URL rewriting).
pub fn render(src string, opts Options) string {
	return render_document(src, opts).html
}

pub struct Document {
pub:
	html  string
	toc   string // list of links to the `##` headings, '' without any
	plain string // text without markup, for search and word counts
}

// render_document renders a page, its table of contents and its text.
pub fn render_document(src string, opts Options) Document {
	mut r := Renderer{
		opts: opts
	}
	body := r.render(src)
	ids := r.outline.ids()
	return Document{
		html:  fill_ids(body, ids)
		toc:   r.outline.table_of_contents(ids)
		plain: r.outline.texts.join(' ')
	}
}

struct Renderer {
	opts    Options
	in_item bool // rendering the content of a list item
	quoted  bool // rendering the content of a quote
	depth   int
mut:
	outline    &Outline        = &Outline{} // shared by the whole document
	out        strings.Builder = strings.new_builder(1024)
	paragraphs []ParagraphSpan // set in list items only
	loose      bool            // a blank line separates two blocks
}

fn (mut r Renderer) render(src string) string {
	// CommonMark requires replacing NUL, and highlight.Batch marks rely on it.
	return r.render_lines(src.replace('\r\n', '\n').replace('\x00', '\uFFFD').split('\n'))
}

fn (mut r Renderer) render_lines(lines []string) string {
	mut i := 0
	mut gap := false
	for i < lines.len {
		line := lines[i]
		trimmed := line.trim_space()
		if trimmed == '' {
			gap = r.out.len > 0
			i++
			continue
		}
		if gap {
			r.loose = true
		}
		if is_hr(trimmed) {
			r.out.write_string('<hr>\n')
			i++
			continue
		}
		if fence_open_len(line) > 0 {
			i = r.fence(lines, i)
			continue
		}
		if h_level := atx_level(line) {
			r.heading(line, h_level)
			i++
			continue
		}
		if r.depth < max_depth && quoted_text(line) != none {
			i = r.blockquote(lines, i)
			continue
		}
		if r.depth < max_depth {
			if marker := list_marker(line) {
				i = r.list(lines, i, marker)
				continue
			}
		}
		// An item can start with an inline tag: `- <kbd>K</kbd> *opens* it`.
		starts_html := starts_block_tag(strip_margin(line))
			|| (is_html_block_start(line) && !(r.in_item && i == 0))
		if starts_html {
			i = r.html_block(lines, i)
			continue
		}
		if i + 1 < lines.len && is_table_separator(lines[i + 1]) && line.contains('|') {
			i = r.table(lines, i)
			continue
		}
		i = r.paragraph(lines, i)
	}
	return r.out.str()
}

fn is_hr(s string) bool {
	if s.len < 3 {
		return false
	}
	c := s[0]
	if c != `-` && c != `*` && c != `_` {
		return false
	}
	mut count := 0
	for ch in s {
		if ch == c {
			count++
		} else if ch != ` ` && ch != `\t` {
			return false
		}
	}
	return count >= 3
}

fn atx_level(line string) ?int {
	mut i := 0
	for i < line.len && line[i] == ` ` {
		i++
	}
	if i > 3 {
		return none
	}
	mut level := 0
	for i < line.len && line[i] == `#` {
		level++
		i++
	}
	if level == 0 || level > 6 {
		return none
	}
	if i < line.len && line[i] != ` ` {
		return none
	}
	return level
}

fn (mut r Renderer) fence(lines []string, start int) int {
	open := lines[start].trim_left(' ')
	open_indent := lines[start].len - open.len
	marker := open[0]
	mut open_len := 0
	for open_len < open.len && open[open_len] == marker {
		open_len++
	}
	info := open[open_len..].trim_space()
	lang, filename := parse_fence_info(info)
	mut buf := strings.new_builder(256)
	mut i := start + 1
	for i < lines.len {
		l := lines[i]
		if fence_close_len(l, marker) >= open_len {
			i++
			break
		}
		if buf.len > 0 {
			buf.write_string('\n')
		}
		buf.write_string(dedent(l, open_indent))
		i++
	}
	code := buf.str()
	r.outline.add_text(code)
	r.out.write_string('<div class="code-wrap reveal" data-lang="')
	r.out.write_string(escape_attr(if lang != '' { lang } else { 'text' }))
	r.out.write_string('"')
	if filename != '' {
		r.out.write_string(' data-filename="')
		r.out.write_string(escape_attr(filename))
		r.out.write_string('"')
	}
	r.out.write_string('><div class="code-meta">')
	if filename != '' {
		r.out.write_string('<span class="code-filename">')
		r.out.write_string(escape_html(filename))
		r.out.write_string('</span>')
	}
	r.out.write_string('<span class="code-lang">')
	r.out.write_string(escape_html(if lang != '' { lang } else { 'text' }))
	r.out.write_string('</span><button class="code-copy mono" type="button" aria-label="Copy code">copy</button></div>')
	if lang != '' && r.opts.batch != unsafe { nil } {
		mut batch := r.opts.batch
		r.out.write_string(batch.add(code, lang))
	} else if lang != '' {
		r.out.write_string(highlight.run(code, lang, highlight.Options{}) or {
			fallback_code_block(code, lang)
		})
	} else {
		r.out.write_string(fallback_code_block(code, lang))
	}
	r.out.write_string('</div>\n')
	return i
}

// parse_fence_info splits a fenced-code info string into (lang, filename).
// Supported forms: `lang`, `lang filename="app.js"`, `lang title="app.js"`.
// Bare second token without quotes is also accepted as a filename:
// `lang app.js`. Empty info yields ('','').
fn parse_fence_info(info string) (string, string) {
	if info == '' {
		return '', ''
	}
	mut sp := info.index(' ') or { return info, '' }
	lang := info[..sp]
	rest := info[sp..].trim_space()
	if rest == '' {
		return lang, ''
	}
	for prefix in ['filename=', 'title=', 'name='] {
		if rest.starts_with(prefix) {
			val := rest[prefix.len..]
			return lang, unquote_attr_value(val)
		}
	}
	return lang, unquote_attr_value(rest)
}

fn unquote_attr_value(s string) string {
	t := s.trim_space()
	if t.len >= 2 && (t[0] == `"` || t[0] == `'`) && t[t.len - 1] == t[0] {
		return t[1..t.len - 1]
	}
	return t
}

fn fallback_code_block(code string, lang string) string {
	cls := if lang != '' { ' class="language-${escape_attr(lang)}"' } else { '' }
	return '<pre><code${cls}>' + escape_html(code) + '\n</code></pre>'
}

// fence_open_len returns the length of the opening fence run on `line`
// (3+ identical backticks or tildes), or 0 if the line isn't a fence opener.
// Any indentation is accepted: a caller that limits it has to check it.
fn fence_open_len(line string) int {
	t := line.trim_left(' ')
	if t.len < 3 {
		return 0
	}
	c := t[0]
	if c != `\`` && c != `~` {
		return 0
	}
	mut n := 0
	for n < t.len && t[n] == c {
		n++
	}
	// "```a``` b" is a line of text with inline code.
	if n < 3 || (c == `\`` && t[n..].contains('`')) {
		return 0
	}
	return n
}

// fence_close_len returns the length of a closing-fence run on `line`
// using the same `marker` char as the opener. Closing fences may have
// leading spaces and trailing whitespace but no info string.
fn fence_close_len(line string, marker u8) int {
	t := line.trim_left(' ')
	mut n := 0
	for n < t.len && t[n] == marker {
		n++
	}
	if n < 3 {
		return 0
	}
	for j := n; j < t.len; j++ {
		if t[j] != ` ` && t[j] != `\t` {
			return 0
		}
	}
	return n
}

// quoted_text returns what follows the `>` of a quote line.
fn quoted_text(line string) ?string {
	text := strip_margin(line)
	if text == '>' {
		return ''
	}
	return if text.starts_with('> ') { text[2..] } else { none }
}

fn (mut r Renderer) blockquote(lines []string, start int) int {
	mut buf := strings.new_builder(256)
	mut i := start
	mut first := true
	mut callout_kind := ''
	mut callout_title := ''
	mut callout_untitled := false
	for i < lines.len {
		content := quoted_text(lines[i]) or { break }
		if first {
			first = false
			if kind, title := parse_callout_marker(content) {
				callout_kind = kind
				if title != '' {
					callout_title = title
				} else {
					callout_title = callout_default_title(kind)
					callout_untitled = true
				}
				i++
				continue
			}
		}
		if buf.len > 0 {
			buf.write_string('\n')
		}
		buf.write_string(content)
		i++
	}
	if callout_kind != '' {
		role := if callout_kind == 'warning' || callout_kind == 'caution' {
			'alert'
		} else {
			'note'
		}
		r.out.write_string('<blockquote role="')
		r.out.write_string(role)
		r.out.write_string('" data-callout="')
		r.out.write_string(escape_attr(callout_kind))
		r.out.write_string('"')
		if callout_untitled {
			r.out.write_string(' data-callout-untitled')
		}
		r.out.write_string('>\n<p class="callout-badge">')
		r.out.write_string(escape_html(callout_default_title(callout_kind)))
		r.out.write_string('</p>\n')
		if !callout_untitled {
			r.out.write_string('<p class="callout-title">')
			r.outline.add_text(inline_text(callout_title))
			r.out.write_string(render_inline(callout_title, r.opts))
			r.out.write_string('</p>\n')
		}
	} else {
		r.out.write_string('<blockquote>\n')
	}
	mut inner := Renderer{
		opts:    r.opts
		quoted:  true
		depth:   r.depth + 1
		outline: r.outline
	}
	r.out.write_string(inner.render(buf.str()))
	r.out.write_string('</blockquote>\n')
	return i
}

const callout_kinds = ['NOTE', 'TIP', 'IMPORTANT', 'WARNING', 'CAUTION']!

fn parse_callout_marker(line string) ?(string, string) {
	if !line.starts_with('[!') {
		return none
	}
	close := line.index_after(']', 2) or { return none }
	kind_upper := line[2..close]
	if kind_upper !in callout_kinds {
		return none
	}
	rest := line[close + 1..]
	return kind_upper.to_lower(), rest.trim_space()
}

fn callout_default_title(kind string) string {
	return match kind {
		'note' { 'Note' }
		'tip' { 'Tip' }
		'important' { 'Important' }
		'warning' { 'Warning' }
		'caution' { 'Caution' }
		else { kind }
	}
}

fn (mut r Renderer) paragraph(lines []string, start int) int {
	mut buf := strings.new_builder(256)
	mut i := start
	for i < lines.len {
		l := lines[i]
		if l.trim_space() == '' {
			break
		}
		if i > start && interrupts_paragraph(l) {
			break
		}
		if buf.len > 0 {
			buf.write_string('\n')
		}
		buf.write_string(l)
		i++
	}
	source := buf.str()
	r.outline.add_text(inline_text(source))
	text := render_inline(source, r.opts)
	if r.in_item {
		begin := r.out.len
		r.out.write_string(text)
		r.paragraphs << ParagraphSpan{
			start: begin
			end:   r.out.len
		}
		r.out.write_string('\n')
		return i
	}
	r.out.write_string('<p>')
	r.out.write_string(text)
	r.out.write_string('</p>\n')
	return i
}

fn interrupts_paragraph(line string) bool {
	if atx_level(line) != none || (indent_of(line) < 4 && fence_open_len(line) > 0) || quoted_text(line) != none
		|| is_hr(line.trim_space()) || closing_marker(strip_margin(line)) != '' {
		return true
	}
	marker := list_marker(line) or { return false }
	// As in CommonMark, so that a line of prose may start with `2024. ` or be a
	// lone `-`.
	return marker.text != '' && (!marker.ordered || marker.number == 1)
}

// is_table_separator reports whether `line` is a GFM table delimiter row
// (e.g. `| --- | :---: | ---: |`). At least one pipe is required; cells
// must contain only dashes with optional leading/trailing colons.
fn is_table_separator(line string) bool {
	t := line.trim_space()
	if !t.contains('|') {
		return false
	}
	cells := split_table_row(t)
	if cells.len == 0 {
		return false
	}
	for c in cells {
		s := c.trim_space()
		if s.len == 0 {
			return false
		}
		mut start := 0
		mut endi := s.len
		if s[0] == `:` {
			start = 1
		}
		if s.len > 1 && s[s.len - 1] == `:` {
			endi = s.len - 1
		}
		if start >= endi {
			return false
		}
		for k := start; k < endi; k++ {
			if s[k] != `-` {
				return false
			}
		}
	}
	return true
}

// split_table_row splits a GFM table row on unescaped `|` separators,
// stripping the optional leading and trailing pipes.
fn split_table_row(line string) []string {
	mut t := line.trim_space()
	if t.starts_with('|') {
		t = t[1..]
	}
	if t.ends_with('|') && !(t.len >= 2 && t[t.len - 2] == `\\`) {
		t = t[..t.len - 1]
	}
	mut cells := []string{}
	mut buf := strings.new_builder(32)
	mut k := 0
	for k < t.len {
		c := t[k]
		if c == `\\` && k + 1 < t.len && t[k + 1] == `|` {
			buf.write_u8(`|`)
			k += 2
			continue
		}
		if c == `|` {
			cells << buf.str()
			buf = strings.new_builder(32)
			k++
			continue
		}
		buf.write_u8(c)
		k++
	}
	cells << buf.str()
	return cells
}

// table_alignments returns one alignment per column derived from the
// separator row: '', 'left', 'right', or 'center'.
fn table_alignments(sep string) []string {
	cells := split_table_row(sep.trim_space())
	mut out := []string{cap: cells.len}
	for c in cells {
		s := c.trim_space()
		left := s.len > 0 && s[0] == `:`
		right := s.len > 0 && s[s.len - 1] == `:`
		if left && right {
			out << 'center'
		} else if right {
			out << 'right'
		} else if left {
			out << 'left'
		} else {
			out << ''
		}
	}
	return out
}

fn (mut r Renderer) table(lines []string, start int) int {
	header := lines[start]
	sep := lines[start + 1]
	headers := split_table_row(header)
	aligns := table_alignments(sep)
	r.out.write_string('<table>\n<thead>\n<tr>')
	for idx, h in headers {
		align := if idx < aligns.len { aligns[idx] } else { '' }
		if align != '' {
			r.out.write_string('<th style="text-align:${align}">')
		} else {
			r.out.write_string('<th>')
		}
		r.outline.add_text(inline_text(h.trim_space()))
		r.out.write_string(render_inline(h.trim_space(), r.opts))
		r.out.write_string('</th>')
	}
	r.out.write_string('</tr>\n</thead>\n')
	mut i := start + 2
	mut body_open := false
	for i < lines.len {
		l := lines[i]
		if l.trim_space() == '' || !l.contains('|') {
			break
		}
		if !body_open {
			r.out.write_string('<tbody>\n')
			body_open = true
		}
		cells := split_table_row(l)
		r.out.write_string('<tr>')
		for idx in 0 .. headers.len {
			align := if idx < aligns.len { aligns[idx] } else { '' }
			cell := if idx < cells.len { cells[idx].trim_space() } else { '' }
			if align != '' {
				r.out.write_string('<td style="text-align:${align}">')
			} else {
				r.out.write_string('<td>')
			}
			r.outline.add_text(inline_text(cell))
			r.out.write_string(render_inline(cell, r.opts))
			r.out.write_string('</td>')
		}
		r.out.write_string('</tr>\n')
		i++
	}
	if body_open {
		r.out.write_string('</tbody>\n')
	}
	r.out.write_string('</table>\n')
	return i
}

// ---- inline ----
fn render_inline(src string, opts Options) string {
	return inline(src, opts, true, 0)
}

// inline_text returns the text that a reader sees, not escaped.
fn inline_text(src string) string {
	return inline(src, Options{}, false, 0)
}

// inline renders emphasis, code, links and so on. Without `as_html`, it only
// removes the markup. `depth` counts the links and the
// images that hold `src`.
fn inline(src string, opts Options, as_html bool, depth int) string {
	mut spans := Spans{}
	mut output := InlineOutput{}
	mut out := strings.new_builder(src.len)
	bytes := src
	mut i := 0
	for i < bytes.len {
		c := bytes[i]
		if !as_html && c !in [`\\`, `\``, `*`, `_`, `~`, `!`, `[`, `<`, `&`] {
			out.write_u8(c)
			i++
			continue
		}
		match c {
			`\\` {
				if i + 1 < bytes.len && is_punct(bytes[i + 1]) {
					escaped := bytes[i + 1..i + 2]
					out.write_string(if as_html { escape_html(escaped) } else { escaped })
					i += 2
					continue
				}
				out.write_u8(c)
				i++
			}
			`\`` {
				end := spans.closing(bytes, i)
				if end > i {
					code := code_span_text(bytes[i..end + 1])
					out.write_string(if as_html {
						'<code>${escape_html(code)}</code>'
					} else {
						code
					})
					i = end + 1
					continue
				}
				run := run_length(bytes, i)
				out.write_string(bytes[i..i + run])
				i += run
			}
			`*`, `_`, `~` {
				size := run_length(bytes, i)
				if c == `~` && size != 2 {
					out.write_string(bytes[i..i + size])
				} else {
					output.pieces << out.str()
					output.add_delimiter(bytes, i, size)
				}
				i += size
			}
			`!` {
				if depth < max_depth && i + 1 < bytes.len && bytes[i + 1] == `[` {
					if label, url, title, advance := parse_link(bytes, i + 1, mut spans) {
						alt := inline(label, opts, false, depth + 1)
						caption := if title != '' { title } else { alt }
						if !as_html {
							out.write_string(caption)
							i += 1 + advance
							continue
						}
						out.write_string('<figure class="article-figure reveal"><img src="')
						out.write_string(escape_attr(resolve_url(url, opts)))
						out.write_string('" alt="')
						out.write_string(escape_attr(alt))
						out.write_string('"')
						if title != '' {
							out.write_string(' title="')
							out.write_string(escape_attr(title))
							out.write_string('"')
						}
						out.write_string(' loading="lazy">')
						if caption != '' {
							out.write_string('<figcaption>')
							out.write_string(escape_attr(caption))
							out.write_string('</figcaption>')
						}
						out.write_string('</figure>')
						i += 1 + advance
						continue
					}
				}
				out.write_u8(c)
				i++
			}
			`[` {
				link := if depth < max_depth { parse_link(bytes, i, mut spans) } else { none }
				if text, url, title, advance := link {
					if !as_html {
						out.write_string(inline(text, opts, false, depth + 1))
						i += advance
						continue
					}
					out.write_string('<a href="')
					out.write_string(escape_attr(resolve_url(url, opts)))
					out.write_string('"')
					if title != '' {
						out.write_string(' title="')
						out.write_string(escape_attr(title))
						out.write_string('"')
					}
					out.write_string('>')
					out.write_string(inline(text, opts, true, depth + 1))
					out.write_string('</a>')
					i += advance
					continue
				}
				out.write_u8(c)
				i++
			}
			`<` {
				if end := autolink_end(bytes, i) {
					url := unescape(bytes[i + 1..end], false)
					if !as_html {
						out.write_string(url)
						i = end + 1
						continue
					}
					out.write_string('<a href="')
					out.write_string(escape_attr(url))
					out.write_string('">')
					out.write_string(escape_html(url))
					out.write_string('</a>')
					i = end + 1
					continue
				}
				if end := spans.raw.end(bytes, i) {
					if as_html {
						out.write_string(bytes[i..end + 1])
					} else if separates_words(tag_name(bytes, i)) {
						out.write_u8(` `)
					}
					i = end + 1
					continue
				}
				out.write_string(if as_html { '&lt;' } else { '<' })
				i++
			}
			`&` {
				if end := entity_end(bytes, i) {
					entity := bytes[i..end]
					out.write_string(if as_html { entity } else { html.unescape(entity, all: true) })
					i = end
					continue
				}
				out.write_string(if as_html { '&amp;' } else { '&' })
				i++
			}
			`>` {
				out.write_string('&gt;')
				i++
			}
			`"` {
				// SmartyPants: open quote at start/after whitespace, close otherwise.
				mut before := i - 1
				for before >= 0 && bytes[before] in [`*`, `_`, `~`] {
					before--
				}
				prev := if before >= 0 { bytes[before] } else { ` ` }
				if prev == ` ` || prev == `\n` || prev == `\t` || prev == `(` || prev == `[` || prev == 0 {
					out.write_string('&ldquo;')
				} else {
					out.write_string('&rdquo;')
				}
				i++
			}
			`'` {
				out.write_string('&rsquo;')
				i++
			}
			`.` {
				if i + 2 < bytes.len && bytes[i + 1] == `.` && bytes[i + 2] == `.` {
					out.write_string('&hellip;')
					i += 3
					continue
				}
				out.write_u8(c)
				i++
			}
			` ` {
				if i + 2 < bytes.len && bytes[i + 1] == ` ` && bytes[i + 2] == `\n` {
					out.write_string('<br>\n')
					i += 3
					continue
				}
				out.write_u8(c)
				i++
			}
			`\n` {
				out.write_u8(`\n`)
				i++
			}
			else {
				out.write_u8(c)
				i++
			}
		}
	}
	output.pieces << out.str()
	return output.finish(as_html)
}

fn is_punct(c u8) bool {
	return (c >= 33 && c <= 47) || (c >= 58 && c <= 64) || (c >= 91 && c <= 96) || (c >= 123 && c <= 126)
}

// code_span_text strips the backticks around `span`, whatever their number, then
// the space on each side that lets the code itself hold backticks.
fn code_span_text(span string) string {
	mut run := 0
	for run < span.len && span[run] == `\`` {
		run++
	}
	text := span[run..span.len - run]
	if text.starts_with(' ') && text.ends_with(' ') && text.trim_space() != '' {
		return text[1..text.len - 1]
	}
	return text
}

// run_length counts the characters equal to the one at `start`, itself included.
fn run_length(s string, start int) int {
	mut end := start + 1
	for end < s.len && s[end] == s[start] {
		end++
	}
	return end - start
}

// Spans finds where the code, the tags and the brackets of a text close. It remembers
// what it has read, so that the text is not searched again from each bracket.
struct Spans {
mut:
	raw      RawHtml
	unclosed map[int]int // length of a run: first index known to have no closing run
	brackets map[int]int // index of a `[`: index of its `]`, -1 without any
}

// closing returns the index of the last backtick of the span opened at `start`, or
// -1 when nothing closes it.
fn (mut c Spans) closing(s string, start int) int {
	count := run_length(s, start)
	if from := c.unclosed[count] {
		if start >= from {
			return -1
		}
	}
	for j := start + count; j < s.len; {
		if s[j] != `\`` {
			j++
			continue
		}
		run := run_length(s, j)
		j += run
		if run == count {
			return j - 1
		}
	}
	c.unclosed[count] = start
	return -1
}

fn autolink_end(s string, start int) ?int {
	scheme := s[start + 1..int_min(start + 9, s.len)]
	if !['http://', 'https://', 'mailto:'].any(scheme.starts_with(it)) {
		return none
	}
	mut i := start + 1
	for i < s.len && s[i] !in [`<`, `>`, ` `, `\n`] {
		i++
	}
	return if i < s.len && s[i] == `>` { i } else { none }
}

// entity_end returns the index that follows the entity that starts at `start`.
fn entity_end(s string, start int) ?int {
	if start + 1 >= s.len {
		return none
	}
	mut i := start + 1
	if s[i] == `#` {
		i++
	}
	for i < s.len && i - start < 12 {
		c := s[i]
		if c == `;` && s[i - 1] !in [`&`, `#`] && s[start..i].to_lower() != '&#x' {
			return i + 1
		}
		if !((c >= `0` && c <= `9`) || (c >= `a` && c <= `z`) || (c >= `A` && c <= `Z`)) {
			return none
		}
		i++
	}
	return none
}

fn resolve_url(url string, opts Options) string {
	if opts.base_url == '' {
		return url
	}
	if url.starts_with('http://') || url.starts_with('https://') || url.starts_with('mailto:') || url.starts_with('#') || url.starts_with('//') {
		return url
	}
	return opts.base_url.trim_right('/') + '/' + url.trim_left('/')
}

// escape_html replaces `<`, `>`, `&` and `"` with their HTML entities.
pub fn escape_html(s string) string {
	if s.index_any('<>&"') < 0 {
		return s
	}
	mut out := strings.new_builder(s.len)
	for c in s {
		match c {
			`<` { out.write_string('&lt;') }
			`>` { out.write_string('&gt;') }
			`&` { out.write_string('&amp;') }
			`"` { out.write_string('&quot;') }
			else { out.write_u8(c) }
		}
	}
	return out.str()
}

// escape_attr escapes the same character set as escape_html — kept as a
// distinct name so attribute-context call sites stay readable.
pub fn escape_attr(s string) string {
	return escape_html(s)
}

// word_count returns the number of whitespace-separated words of a text.
pub fn word_count(text string) int {
	return text.fields().len
}

// reading_time returns the minutes needed to read `words` words, at 200 a minute
// and with a minimum of 1.
pub fn reading_time(words int) int {
	return if words < 400 { 1 } else { words / 200 }
}

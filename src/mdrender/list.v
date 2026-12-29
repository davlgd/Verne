// Lists. An item is a document of its own: its lines are gathered, stripped of
// their indentation, and rendered by a nested Renderer.
module mdrender

import strings

// Lists nested deeper than this are rendered as text, so that a line such as
// `- * - * …` cannot exhaust the stack.
const max_list_depth = 64

struct ListMarker {
	ordered bool
	number  int
	indent  int    // columns before the marker
	width   int    // columns before the text of the item
	text    string // what follows the marker on its line
}

// ParagraphSpan locates a paragraph of a list item in the item's output. Whether
// it gets a `<p>` is only known once every item of the list has been read.
struct ParagraphSpan {
	start int
	end   int
}

struct ListItem {
	html       string
	paragraphs []ParagraphSpan
	loose      bool
}

fn list_marker(line string) ?ListMarker {
	t := line.trim_left(' \t')
	mut size := 0
	for size < t.len && t[size].is_digit() {
		size++
	}
	ordered := size > 0
	if ordered {
		if size > 9 || size >= t.len || t[size] !in [`.`, `)`] {
			return none
		}
	} else if t.len == 0 || t[0] !in [`-`, `*`, `+`] {
		return none
	}
	number := t[..size].int()
	size++
	if size >= t.len || t[size] != ` ` {
		return none
	}
	text := t[size..].trim_left(' ')
	spaces := t.len - size - text.len
	indent := indent_of(line)
	return ListMarker{
		ordered: ordered
		number:  number
		indent:  indent
		width:   indent + size + if spaces > 4 || text == '' { 1 } else { spaces }
		text:    text
	}
}

fn (mut r Renderer) list(lines []string, start int, first ListMarker) int {
	mut items := []ListItem{}
	mut i := start
	mut end := start
	for i < lines.len {
		marker := list_marker(lines[i]) or { break }
		if marker.ordered != first.ordered || is_hr(lines[i].trim_space()) {
			break
		}
		mut body := [marker.text]
		mut fence := next_fence('', marker.text)
		mut width := 0
		i++
		end = i
		for i < lines.len {
			line := lines[i]
			if line.trim_space() == '' {
				i++
				continue
			}
			indent := indent_of(line)
			// Two columns are enough to belong to the item, even under `1. `,
			// whose text starts at the third: authors rarely count them.
			if indent >= marker.indent + 2 {
				if width == 0 {
					width = if indent < marker.width { indent } else { marker.width }
				}
			} else if i > end || fence != '' || !is_lazy_continuation(body.last(), line) {
				break
			}
			for blank in lines[end..i] {
				body << dedent(blank, width)
			}
			body << dedent(line, width)
			fence = next_fence(fence, body.last())
			i++
			end = i
		}
		items << r.list_item(body)
	}
	tag := if first.ordered { 'ol' } else { 'ul' }
	r.out.write_string('<${tag}')
	if first.ordered && first.number != 1 {
		r.out.write_string(' start="${first.number}"')
	}
	r.out.write_string('>\n')
	loose := items.any(it.loose)
	for item in items {
		r.out.write_string('<li>')
		r.out.write_string(item.render(loose))
		r.out.write_string('</li>\n')
	}
	r.out.write_string('</${tag}>\n')
	return end
}

// is_lazy_continuation reports whether `line`, which is not indented, goes on
// with the text of the item whose last line is `previous`:
//
//   1. a long step
//   wrapped here
fn is_lazy_continuation(previous string, line string) bool {
	text := after_markers(previous)
	return text != '' && !text.starts_with('>') && !interrupts_paragraph(text)
		&& !interrupts_paragraph(line) && list_marker(line) == none && !is_html_block_start(line)
		&& !line.contains('|')
}

// next_fence returns the fence still open after `line`, given the one open
// before it; '' stands for none.
fn next_fence(open string, line string) string {
	if open != '' {
		return if fence_close_len(line, open[0]) >= open.len { '' } else { open }
	}
	text := after_markers(line).trim_left(' ')
	return text[..fence_open_len(text)]
}

fn after_markers(line string) string {
	mut text := line
	for _ in 0 .. max_list_depth {
		marker := list_marker(text) or { break }
		text = marker.text
	}
	return text
}

fn (r &Renderer) list_item(lines []string) ListItem {
	mut inner := Renderer{
		opts:       r.opts
		in_item:    true
		list_depth: r.list_depth + 1
	}
	html := inner.render_lines(lines)
	return ListItem{
		html:       html
		paragraphs: inner.paragraphs
		loose:      inner.loose
	}
}

// render returns the content of the `<li>`. In a loose list, one where a blank
// line separates two blocks of an item, paragraphs are wrapped in `<p>`.
fn (item ListItem) render(loose bool) string {
	starts_with_text := item.paragraphs.len > 0 && item.paragraphs[0].start == 0
	mut out := strings.new_builder(item.html.len + 16)
	if item.html != '' && (loose || !starts_with_text) {
		out.write_string('\n')
	}
	mut at := 0
	for p in item.paragraphs {
		out.write_string(item.html[at..p.start])
		if loose {
			out.write_string('<p>')
		}
		out.write_string(item.html[p.start..p.end])
		if loose {
			out.write_string('</p>')
		}
		at = p.end
	}
	rest := item.html[at..]
	if loose || rest != '\n' {
		out.write_string(rest)
	}
	return out.str()
}

fn indent_of(line string) int {
	mut col := 0
	for c in line {
		if c == ` ` {
			col++
		} else if c == `\t` {
			col += 4 - col % 4
		} else {
			break
		}
	}
	return col
}

// dedent removes up to `width` columns of indentation. A tab that spans the
// limit leaves the columns beyond it as spaces.
fn dedent(line string, width int) string {
	mut col := 0
	mut i := 0
	for i < line.len && col < width {
		if line[i] == ` ` {
			col++
		} else if line[i] == `\t` {
			col += 4 - col % 4
		} else {
			break
		}
		i++
	}
	return if col > width { ' '.repeat(col - width) + line[i..] } else { line[i..] }
}

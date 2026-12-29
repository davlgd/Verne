// Lists. An item is a document of its own: its lines are gathered, stripped of
// their indentation, and rendered by a nested Renderer.
module mdrender

import strings

// Lists and quotes nested deeper than this are rendered as text, so that a line
// such as `- > - > …` cannot exhaust the stack.
const max_depth = 64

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
	// An editor that strips trailing spaces leaves an empty item as a bare marker.
	if size < t.len && t[size] != ` ` {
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
		mut state := BlockTracker{}.next(lines, i)
		mut width := marker.width
		mut body := [marker.text]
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
				// The code of an open fence keeps its margin, unless the line leaves the
				// item that holds the fence.
				if indent < width
					&& (state.open.fence == '' || indent < state.items.last().needed) {
					width = indent
				}
			} else if i > end || !state.open.text || !is_wrapped_text(lines, i) {
				break
			}
			for gathered in end .. i + 1 {
				state = state.next(lines, gathered)
				body << dedent(lines[gathered], width)
			}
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

// OpenBlock tells what the last line read belongs to. In a list item, only text
// can go on without indentation.
struct OpenBlock {
	text   bool
	header bool // the text is one line, that can be the header of a table
	table  bool
	html   bool
	fence  string // the run of characters that opened it, '' outside code
}

// goes_on_with reports whether `line` only adds to the open text or HTML block,
// whatever it looks like.
fn (b OpenBlock) goes_on_with(line string) bool {
	return b.html || (b.text && !interrupts_paragraph(line))
}

// next returns the block open once `line` is read. The indentation of the item
// that holds it has been removed.
fn (b OpenBlock) next(line string) OpenBlock {
	goes_on := b.goes_on_with(line)
	fence := if goes_on { '' } else { next_fence(b.fence, line) }
	if b.fence != '' || fence != '' {
		return OpenBlock{
			fence: fence
		}
	}
	if line.trim_space() == '' {
		return OpenBlock{}
	}
	if (b.table && line.contains('|')) || (b.header && is_table_separator(line)) {
		return OpenBlock{
			table: true
		}
	}
	if goes_on {
		return OpenBlock{
			text: b.text
			html: b.html
		}
	}
	text := strip_margin(after_markers(line))
	if starts_block_tag(text) || is_html_block_start(line) {
		return OpenBlock{
			html: true
		}
	}
	is_text := text != '' && !interrupts_paragraph(text)
	return OpenBlock{
		text:   is_text
		header: is_text && text.contains('|')
	}
}

// is_wrapped_text reports whether the line at `i`, which is not indented, can go
// on with the text of the item above it:
//
//   1. a long step
//   wrapped here
fn is_wrapped_text(lines []string, i int) bool {
	line := lines[i]
	if interrupts_paragraph(line) || list_marker(line) != none
		|| starts_block_tag(strip_margin(line)) {
		return false
	}
	return !(line.contains('|') && i + 1 < lines.len && is_table_separator(lines[i + 1]))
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

// OpenItem is a list item that the next lines can belong to.
struct OpenItem {
	needed int // columns a line needs to stay in the item
	text   int // columns before the text of the item
}

// BlockTracker follows the list items and the code blocks of a source read line by
// line.
struct BlockTracker {
	open   OpenBlock
	items  []OpenItem
	inside bool   // the line belongs to a code block, its fences included
	edge   bool   // the line is a fence
	text   string // the line without the indentation and the markers of its items
}

// next returns the state once the line at `i` is read. A block ends with the list
// item that holds it, even without a closing fence.
fn (c BlockTracker) next(lines []string, i int) BlockTracker {
	mut line := lines[i]
	mut open := c.open
	mut items := c.items.clone()
	indent := indent_of(line)
	if items.len > 0 && indent < items.last().needed && line.trim_space() != '' {
		kept := items.filter(indent >= it.needed)
		// The renderer reads the line without the indentation of the items it stays in.
		margin := if kept.len > 0 { kept.last().text } else { 0 }
		following := if i + 1 < lines.len { lines[i + 1] } else { '' }
		if !open.text || !is_wrapped_text([dedent(line, margin), following], 0) {
			items = kept.clone()
			open = OpenBlock{}
		}
	}
	if open.fence == '' && line.trim_space() != '' {
		items = narrow(items, indent)
	}
	was_code := open.fence != ''
	// A line can be indented less than the text of the item that holds it.
	text_column := if items.len > 0 { items.last().text } else { 0 }
	column := if indent < text_column { indent } else { text_column }
	line = dedent(line, column)
	mut text := line
	if !was_code && !open.goes_on_with(line) {
		items << started_items(line, column)
		text = after_markers(line)
	}
	open = open.next(line)
	is_code := open.fence != ''
	return BlockTracker{
		open:   open
		items:  items
		inside: was_code || is_code
		edge:   was_code != is_code
		text:   text
	}
}

// narrow applies the rule of `Renderer.list`: a line indented less than the text of
// its item reduces the margin removed from there on, for the items inside it too.
fn narrow(items []OpenItem, indent int) []OpenItem {
	mut out := []OpenItem{cap: items.len}
	mut shift := 0
	for item in items {
		needed := item.needed - shift
		text := item.text - shift
		if indent >= needed && indent < text {
			shift += text - indent
		}
		out << OpenItem{
			needed: needed
			text:   item.text - shift
		}
	}
	return out
}

// item_marker returns the marker of the list item that `line` starts: `* * *` is
// a rule, not nested items.
fn item_marker(line string) ?ListMarker {
	return if is_hr(line.trim_space()) { none } else { list_marker(line) }
}

// started_items returns the list items started on `line`, whose first `column`
// columns have been removed.
fn started_items(line string, column int) []OpenItem {
	mut items := []OpenItem{}
	mut text := line
	mut start := column
	for _ in 0 .. max_depth {
		marker := item_marker(text) or { break }
		items << OpenItem{
			needed: start + marker.indent + 2
			text:   start + marker.width
		}
		start += marker.width
		text = marker.text
	}
	return items
}

fn after_markers(line string) string {
	mut text := line
	for _ in 0 .. max_depth {
		marker := item_marker(text) or { break }
		text = marker.text
	}
	return text
}

fn (r &Renderer) list_item(lines []string) ListItem {
	mut inner := Renderer{
		opts:    r.opts
		in_item: true
		depth:   r.depth + 1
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

// strip_margin removes the one to three spaces that may precede a block. Beyond
// that, the line is returned as is.
fn strip_margin(line string) string {
	text := line.trim_left(' ')
	return if line.len - text.len < 4 { text } else { line }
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

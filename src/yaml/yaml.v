// Module yaml is a small YAML subset parser, sufficient for Verne's needs:
// site config (`verne.yaml`) and post frontmatter.
//
// Supported:
//   - block-style maps (key: value, optionally nested via indentation)
//   - block-style lists (`- item`)
//   - scalars: bare, double-quoted, single-quoted
//   - numbers and booleans (true/false/yes/no/on/off)
//   - flow lists and maps (`[a, b]`, `{a: 1}`) that end on the line they start
//   - block scalars `|` (literal, preserves newlines) and `>` (folded)
//   - comments (`#` to end of line, outside quoted strings)
//   - empty lines
//
// Not supported (deliberately):
//   - flow lists and maps that span several lines
//   - a pair without braces in a flow list (`[a: b]`), and a key without a colon
//     in a flow map (`{a}`): both are errors
//   - anchors (&) and references (*)
//   - custom tags (!!str etc.)
//   - the indicators of a block scalar: `|-` and `|+` are read as `|`, which ends
//     with one newline, `>-` and `>+` as `>`, which ends with none
//   - the blanks that end a line of a block scalar, which are dropped, and the
//     tabs that indent it further, which become 4 spaces
//   - block scalars as items of a list (`- |`): only a key can hold one
//   - the line breaks around the more indented lines of a `>` block: they are
//     folded like the others
//   - a list written on the line of an item (`- - a`)
//   - texts that go on over several lines without `|` or `>`, and a text written
//     alone on the line under its key or its `-`: an error, unless the text
//     starts with a one-line list (`[WIP] a title`)
//   - the indentation indicator of a block scalar (`|2`), which is read as text
//   - the escapes of a double-quoted text other than `\n`, `\t`, `\r`, `\"` and
//     `\\`: they are kept as written (`"\u00e9"`)
//   - multi-document streams (---)
//
// All errors give the line (`at line N`); the callers add the path of the file.
module yaml

import strings

pub type Value = Boolean | Decimal | []Value | i64 | map[string]Value | string

// Boolean keeps the text written by the author: `no` is also a language code.
pub struct Boolean {
pub:
	value bool
	text  string
}

// Decimal is a number with a fraction or an exponent, as written: `1.10` is also
// a version.
pub struct Decimal {
pub:
	text string
}

pub fn parse(src string) !map[string]Value {
	source := src.split_into_lines()
	mut p := Parser{
		source: source
		lines:  tokenize(source)
	}
	out := p.parse_map()!
	if p.pos < p.lines.len {
		line := p.lines[p.pos]
		return if line.starts_item() { line.not_a_key() } else { line.misplaced() }
	}
	return out
}

// str_or returns the text of a string or a number, or `default` otherwise. A
// setting that is `false` is therefore not set: see `text_or` for names.
pub fn (v Value) str_or(default string) string {
	return match v {
		string { v }
		i64 { v.str() }
		Decimal { v.text }
		else { default }
	}
}

// text_or returns the text of any scalar as the author wrote it, or `default`
// for a list or a map.
pub fn (v Value) text_or(default string) string {
	return match v {
		Boolean { v.text }
		else { v.str_or(default) }
	}
}

// text_if_set returns the text of a scalar as the author wrote it. `false`, a
// list and a map are empty: the setting is not set.
pub fn (v Value) text_if_set() string {
	return if v is Boolean && !v.value { '' } else { v.text_or('') }
}

// text returns the text of any scalar as the author wrote it, and refuses a list
// or a map, which a title such as `[WIP]` reads as.
pub fn (v Value) text() !string {
	if v is []Value || v is map[string]Value {
		return error('is a list or a map: put it in quotes if it is a text')
	}
	return v.text_or('')
}

// setting returns the text of a setting that `false` turns off, such as an
// address: `false` is empty. It refuses `true`, a list and a map.
pub fn (v Value) setting() !string {
	if v is Boolean {
		if v.value {
			return error('is `${v.text}`, a boolean: write a text, or `false` to turn it off')
		}
		return ''
	}
	return v.text()!
}

// as_string returns the value as a string, or none if it is another variant.
pub fn (v Value) as_string() ?string {
	return match v {
		string { v }
		else { none }
	}
}

// as_list returns the value as a list, or none if it is another variant.
pub fn (v Value) as_list() ?[]Value {
	return match v {
		[]Value { v }
		else { none }
	}
}

// as_map returns the value as a map, or none if it is another variant.
pub fn (v Value) as_map() ?map[string]Value {
	return match v {
		map[string]Value { v }
		else { none }
	}
}

// as_bool returns the value as a bool, or none if it is another variant.
pub fn (v Value) as_bool() ?bool {
	return match v {
		Boolean { v.value }
		else { none }
	}
}

struct Line {
	num     int
	indent  int
	content string
}

fn (l Line) starts_item() bool {
	return l.content.starts_with('- ') || l.content == '-'
}

fn (l Line) not_a_key() IError {
	return error('yaml: expected key: value at line ${l.num}: "${l.content}"')
}

fn (l Line) misplaced() IError {
	return error('yaml: unexpected indentation at line ${l.num}: "${l.content}"')
}

// key returns the text of a key, without its quotes.
fn (l Line) key(src string) !string {
	if src == '' || src[0] !in [`"`, `'`] {
		return src
	}
	return l.inline_value(src)!.text()
}

fn (l Line) inline_value(src string) !Value {
	return parse_inline(src) or { error('yaml: ${err} at line ${l.num}: "${l.content}"') }
}

struct Parser {
	source []string
mut:
	lines []Line // without the comments and the empty lines
	pos   int
}

fn tokenize(source []string) []Line {
	mut out := []Line{}
	mut num := 0
	for raw in source {
		num++
		stripped := strip_comment(raw)
		if stripped.trim_space() == '' {
			continue
		}
		out << Line{
			num:     num
			indent:  columns(stripped)
			content: stripped.trim_left(' \t')
		}
	}
	return out
}

// columns returns the width of the blanks that start a line. A tab counts as 4
// spaces: YAML forbids it there, but some editors write it.
fn columns(line string) int {
	mut width := 0
	for c in line {
		match c {
			` ` { width++ }
			`\t` { width += 4 }
			else { break }
		}
	}
	return width
}

fn strip_comment(s string) string {
	mut scan := Scanner{}
	for i, c in s {
		if c == `#` && scan.quote == 0 && (i == 0 || s[i - 1] in [` `, `\t`]) {
			return s[..i].trim_right(' \t')
		}
		scan.read(s, i)
	}
	return s.trim_right(' \t')
}

// Scanner follows a line character by character, to know which `#` and `:` are
// text. A quote only opens a text where a key or a value starts: those of
// `don't`, `15''` or `Summer of '69` are characters like others.
struct Scanner {
mut:
	quote   u8 // the quote that is open, or 0
	escaped bool
	closed  u8 // the quote that the previous character closed, or 0
	starts  bool = true // a key or a value can start here
	items   bool = true // only `- ` was read
	depth   int  // of the one-line lists and maps
	keyed   bool // the colon that ends the key of the line was read
}

fn (mut s Scanner) read(line string, i int) {
	c := line[i]
	closed := s.closed
	s.closed = 0
	if s.quote != 0 {
		if s.escaped {
			s.escaped = false
		} else if c == `\\` && s.quote == `"` {
			s.escaped = true
		} else if c == s.quote {
			s.closed = c
			s.quote = 0
		}
		return
	}
	if c in [` `, `\t`] {
		return
	}
	before_blank := i + 1 == line.len || line[i + 1] in [` `, `\t`]
	if c == `-` && s.items && before_blank {
		return
	}
	s.items = false
	opens := s.starts
	s.starts = false
	match c {
		`"`, `'` {
			// `''` is an apostrophe inside single quotes: closed, then open again.
			if opens || (c == `'` && closed == c) {
				s.quote = c
			}
		}
		`[`, `{` {
			if opens {
				s.depth++
				s.starts = true
			}
		}
		`]`, `}` {
			if s.depth > 0 {
				s.depth--
			}
		}
		`,` {
			s.starts = s.depth > 0
		}
		`:` {
			if s.depth > 0 {
				// `{"a":'b'}` needs no space.
				s.starts = before_blank || closed != 0
			} else if before_blank && !s.keyed {
				s.starts = true
				s.keyed = true
			}
		}
		else {}
	}
}

// parse_map reads the keys at the column of the next line.
fn (mut p Parser) parse_map() !map[string]Value {
	mut out := map[string]Value{}
	first := p.pos
	for p.pos < p.lines.len {
		line := p.lines[p.pos]
		if line.indent < p.lines[first].indent {
			break
		}
		if line.indent > p.lines[first].indent {
			return line.misplaced()
		}
		if line.starts_item() {
			break
		}
		colon := find_colon(line.content) or {
			return line.not_a_key()
		}
		key := line.key(line.content[..colon].trim_space())!
		rest := line.content[colon + 1..].trim_space()
		p.pos++
		if rest == '|' || rest == '|-' || rest == '|+' {
			out[key] = Value(p.parse_block_scalar(line, true))
		} else if rest == '>' || rest == '>-' || rest == '>+' {
			out[key] = Value(p.parse_block_scalar(line, false))
		} else if rest == '' {
			// nested map or list
			if p.pos < p.lines.len && p.lines[p.pos].indent > line.indent {
				out[key] = p.parse_nested()!
			} else if p.pos < p.lines.len && p.lines[p.pos].indent == line.indent && p.lines[p.pos].starts_item() {
				// The items of a list can be at the same column as its key.
				out[key] = Value(p.parse_list(line.indent)!)
			} else {
				out[key] = Value('')
			}
		} else {
			out[key] = line.inline_value(rest)!
		}
	}
	return out
}

// parse_nested reads the value indented under a key or a `-`.
fn (mut p Parser) parse_nested() !Value {
	next := p.lines[p.pos]
	// `[x]: one` is the first key of a map.
	if next.content[0] in [`[`, `{`] && find_colon(next.content) == none {
		p.pos++
		return next.inline_value(next.content)
	}
	return if next.starts_item() {
		Value(p.parse_list(next.indent)!)
	} else {
		Value(p.parse_map()!)
	}
}

fn (mut p Parser) parse_list(min_indent int) ![]Value {
	mut out := []Value{}
	for p.pos < p.lines.len {
		line := p.lines[p.pos]
		if line.indent < min_indent {
			break
		}
		if line.indent > min_indent {
			return line.misplaced()
		}
		if !line.starts_item() {
			break
		}
		rest := if line.content == '-' { '' } else { line.content[2..].trim_space() }
		p.pos++
		if rest == '' {
			if p.pos < p.lines.len && p.lines[p.pos].indent > line.indent {
				out << p.parse_nested()!
			} else {
				out << Value('')
			}
		} else if find_colon(rest) != none {
			// The other keys of the map are at the column of the first one.
			p.pos--
			p.lines[p.pos] = Line{
				num:     line.num
				indent:  line.indent + 1 + columns(line.content[1..])
				content: rest
			}
			out << Value(p.parse_map()!)
		} else {
			out << line.inline_value(rest)!
		}
	}
	return out
}

// parse_block_scalar reads the lines indented under a `|` or a `>` written on
// `key`. They are text, their `#` included, so it takes them from the source.
fn (mut p Parser) parse_block_scalar(key Line, literal bool) string {
	mut buf := strings.new_builder(64)
	mut base := -1
	mut blanks := 0
	mut last := key.num // the first line has the number 1
	for num in key.num .. p.source.len {
		text := p.source[num].trim(' \t')
		if text == '' {
			blanks++
			continue
		}
		indent := columns(p.source[num])
		if indent <= key.indent || indent < base {
			break
		}
		if base == -1 {
			base = indent
			buf.write_string('\n'.repeat(blanks))
		} else if literal || blanks > 0 {
			buf.write_string('\n'.repeat(if literal { blanks + 1 } else { blanks }))
		} else {
			buf.write_string(' ')
		}
		if indent > base {
			buf.write_string(' '.repeat(indent - base))
		}
		buf.write_string(text)
		blanks = 0
		last = num + 1
	}
	if literal && base != -1 {
		buf.write_string('\n')
	}
	for p.pos < p.lines.len && p.lines[p.pos].num <= last {
		p.pos++
	}
	return buf.str()
}

// find_colon returns the position of the colon that ends the key of a line.
fn find_colon(s string) ?int {
	mut scan := Scanner{}
	for i, c in s {
		if c == `:` && scan.quote == 0 && scan.depth == 0
			&& (i + 1 == s.len || s[i + 1] in [` `, `\t`]) {
			return i
		}
		scan.read(s, i)
	}
	return none
}

fn scalar(raw string) Value {
	s := raw.trim_space()
	if s.len == 0 {
		return Value('')
	}
	if s.len >= 2 && s[0] == `"` && s[s.len - 1] == `"` {
		return Value(unquote_double(s[1..s.len - 1]))
	}
	if s.len >= 2 && s[0] == `'` && s[s.len - 1] == `'` {
		return Value(s[1..s.len - 1].replace("''", "'"))
	}
	lower := s.to_lower()
	match lower {
		'true', 'yes', 'on' {
			return Value(Boolean{ value: true, text: s })
		}
		'false', 'no', 'off' {
			return Value(Boolean{ value: false, text: s })
		}
		'null', '~' {
			return Value('')
		}
		else {}
	}

	if i := try_int(s) {
		// `007` or `+1` would lose what the author wrote.
		return if i.str() == s { Value(i) } else { Value(s) }
	}
	if is_decimal(s) {
		return Value(Decimal{ text: s })
	}
	return Value(s)
}

fn unquote(s string) string {
	if s.len >= 2 && s[0] == `"` && s[s.len - 1] == `"` {
		return unquote_double(s[1..s.len - 1])
	}
	if s.len >= 2 && s[0] == `'` && s[s.len - 1] == `'` {
		return s[1..s.len - 1].replace("''", "'")
	}
	return s
}

fn unquote_double(s string) string {
	mut out := strings.new_builder(s.len)
	mut i := 0
	for i < s.len {
		c := s[i]
		if c == `\\` && i + 1 < s.len {
			n := s[i + 1]
			match n {
				`n` {
					out.write_string('\n')
				}
				`t` {
					out.write_string('\t')
				}
				`r` {
					out.write_string('\r')
				}
				`"` {
					out.write_string('"')
				}
				`\\` {
					out.write_string('\\')
				}
				else {
					out.write_u8(c)
					out.write_u8(n)
				}
			}

			i += 2
		} else {
			out.write_u8(c)
			i++
		}
	}
	return out.str()
}

fn try_int(s string) ?i64 {
	if s == '' {
		return none
	}
	mut i := 0
	if s[0] == `-` || s[0] == `+` {
		if s.len == 1 {
			return none
		}
		i = 1
	}
	for ; i < s.len; i++ {
		if s[i] < `0` || s[i] > `9` {
			return none
		}
	}
	return s.i64()
}

fn is_decimal(s string) bool {
	mut seen_dot := false
	mut seen_e := false
	mut digits := 0 // in the part being read: before or after the exponent
	mut i := 0
	if s == '' {
		return false
	}
	if s[0] == `-` || s[0] == `+` {
		i = 1
	}
	if i == s.len {
		return false
	}
	for ; i < s.len; i++ {
		c := s[i]
		if c >= `0` && c <= `9` {
			digits++
			continue
		}
		if c == `.` && !seen_dot && !seen_e {
			seen_dot = true
			continue
		}
		if (c == `e` || c == `E`) && !seen_e && digits > 0 {
			seen_e = true
			digits = 0
			if i + 1 < s.len && (s[i + 1] == `+` || s[i + 1] == `-`) {
				i++
			}
			continue
		}
		return false
	}
	return digits > 0 && (seen_dot || seen_e)
}

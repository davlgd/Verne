// Flow lists and maps: `[a, b]` and `{a: 1}`, on a single line.
module yaml

const max_flow_depth = 32

struct FlowParser {
	src string
mut:
	pos int
}

// parse_inline reads the value written after a key or a `- `.
fn parse_inline(src string) !Value {
	mut p := FlowParser{
		src: src
	}
	if src[0] in [`"`, `'`] {
		text := p.scalar_text()!
		if p.pos < src.len {
			return error('unexpected `${src[p.pos..].trim_space()}` after the closing quote: put the whole text in quotes')
		}
		return scalar(text)
	}
	if src[0] !in [`[`, `{`] {
		return scalar(src)
	}
	value := p.collection(0)!
	rest := src[p.pos..].trim_space()
	if rest == '' {
		return value
	}
	if src[0] == `{` || rest[0] in [`,`, `]`, `}`] {
		return error('unexpected `${rest}` after the list or the map: remove it, or put the whole text in quotes')
	}
	// `[WIP] a title` is a text.
	return Value(src)
}

fn (mut p FlowParser) collection(depth int) !Value {
	if depth > max_flow_depth {
		return error('lists and maps are nested too deeply')
	}
	is_map := p.src[p.pos] == `{`
	close := if is_map { u8(`}`) } else { u8(`]`) }
	p.pos++
	mut list := []Value{}
	mut entries := map[string]Value{}
	for {
		if p.peek()! == close {
			p.pos++
			break
		}
		if is_map {
			key := unquote(p.scalar_text()!)
			if p.peek()! != `:` {
				return error('expected `key: value` between { and }, or quotes around the text')
			}
			p.pos++
			entries[key] = if p.peek()! in [`,`, close] { Value('') } else { p.value(depth)! }
		} else {
			list << p.value(depth)!
		}
		c := p.peek()!
		if c == `,` {
			p.pos++
		} else if c != close {
			return error('expected `,` or `${close.ascii_str()}` before `${p.src[p.pos..]}`, or quotes around the text')
		}
	}
	return if is_map { Value(entries) } else { Value(list) }
}

fn (mut p FlowParser) value(depth int) !Value {
	return if p.peek()! in [`[`, `{`] { p.collection(depth + 1)! } else { scalar(p.scalar_text()!) }
}

// peek returns the next character that is not a space.
fn (mut p FlowParser) peek() !u8 {
	for p.pos < p.src.len && p.src[p.pos] in [` `, `\t`] {
		p.pos++
	}
	if p.pos == p.src.len {
		return error('`${p.src[..1]}` is not closed on its line: close it there, write one entry per line, or put the text in quotes')
	}
	return p.src[p.pos]
}

// scalar_text returns the text of a key or a value, its quotes included.
fn (mut p FlowParser) scalar_text() !string {
	quote := p.peek()!
	start := p.pos
	if quote in [`"`, `'`] {
		p.pos++
		for p.pos < p.src.len {
			c := p.src[p.pos]
			// `''` is an apostrophe inside single quotes.
			escaped := if quote == `"` {
				c == `\\`
			} else {
				c == quote && p.pos + 1 < p.src.len && p.src[p.pos + 1] == quote
			}
			if c == quote && !escaped {
				break
			}
			p.pos += if escaped { 2 } else { 1 }
		}
		if p.pos >= p.src.len {
			return error('a quote is not closed on its line')
		}
		p.pos++
		return p.src[start..p.pos]
	}
	for p.pos < p.src.len && p.src[p.pos] !in [`,`, `[`, `]`, `{`, `}`] {
		if p.src[p.pos] == `:` && (p.pos + 1 == p.src.len || p.src[p.pos + 1] in [` `, `\t`, `,`,
			`]`, `}`]) {
			break
		}
		p.pos++
	}
	if p.pos == start {
		return error('an entry is empty: put the text in quotes if it is not a list or a map')
	}
	return p.src[start..p.pos].trim_space()
}

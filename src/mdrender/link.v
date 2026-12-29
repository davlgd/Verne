// Inline links and images: `[text](url "title")`.
module mdrender

import encoding.html
import strings

// parse_link reads the link that starts at `start`, and returns its text, its
// address, its title and its length.
fn parse_link(s string, start int, mut spans Spans) ?(string, string, string, int) {
	close := spans.closing_bracket(s, start)?
	if close + 1 >= s.len || s[close + 1] != `(` {
		return none
	}
	begin := skip_spaces(s, close + 2)
	mut url, mut i := link_destination(s, begin)?
	mut title := ''
	next := skip_spaces(s, i)
	if next > i && next < s.len && s[next] in [`"`, `'`, `(`] {
		title, i = link_title(s, next)?
	}
	i = skip_spaces(s, i)
	if i >= s.len || s[i] != `)` {
		return none
	}
	return s[start + 1..close], url, title, i + 1 - start
}

// closing_bracket returns the index of the `]` that matches the `[` at `start`.
fn (mut c Spans) closing_bracket(s string, start int) ?int {
	if start !in c.brackets {
		c.match_brackets(s, start)
	}
	close := c.brackets[start]
	return if close < 0 { none } else { close }
}

// match_brackets reads the text until the `[` at `start` is closed.
fn (mut c Spans) match_brackets(s string, start int) {
	mut open := []int{}
	for i := start; i < s.len; i++ {
		match s[i] {
			`\\` {
				i++
			}
			`\`` {
				// The brackets of a code span do not count, nor do those of a tag.
				end := c.closing(s, i)
				i = if end > i { end } else { i + run_length(s, i) - 1 }
			}
			`<` {
				i = autolink_end(s, i) or { c.raw.end(s, i) or { i } }
			}
			`[` {
				open << i
			}
			`]` {
				c.brackets[open.pop()] = i
				if open.len == 0 {
					return
				}
			}
			else {}
		}
	}
	for i in open {
		c.brackets[i] = -1
	}
}

// The limit of the reference implementation of CommonMark. Without one, each link
// that is never closed would be read to the end of the text.
const max_parens = 32

// link_destination returns the address and the index that follows it. Without
// `<` and `>` around it, its parentheses must be balanced.
fn link_destination(s string, start int) ?(string, int) {
	bracketed := start < s.len && s[start] == `<`
	mut depth := 0
	mut i := if bracketed { start + 1 } else { start }
	for ; i < s.len; i++ {
		c := s[i]
		if c == `\\` && i + 1 < s.len && is_punct(s[i + 1]) {
			i++
		} else if bracketed {
			if c == `>` {
				return unescape(s[start + 1..i], true), i + 1
			}
			if c in [`\n`, `<`] {
				return none
			}
		} else if c in [` `, `\t`, `\n`] || (c == `)` && depth == 0) {
			break
		} else if c == `(` {
			depth++
			if depth > max_parens {
				return none
			}
		} else if c == `)` {
			depth--
		}
	}
	if bracketed || depth != 0 {
		return none
	}
	return unescape(s[start..i], true), i
}

fn link_title(s string, start int) ?(string, int) {
	close := if s[start] == `(` { u8(`)`) } else { s[start] }
	for i := start + 1; i < s.len; i++ {
		if s[i] == `\\` {
			i++
		} else if s[i] == `(` && close == `)` {
			return none
		} else if s[i] == close {
			return unescape(s[start + 1..i], true), i + 1
		}
	}
	return none
}

fn skip_spaces(s string, start int) int {
	mut i := start
	for i < s.len && s[i] in [` `, `\t`, `\n`] {
		i++
	}
	return i
}

// unescape decodes the entities and, with `backslashes`, removes the backslash before
// each punctuation character.
fn unescape(s string, backslashes bool) string {
	if !s.contains_any('\\&') {
		return s
	}
	mut out := strings.new_builder(s.len)
	for i := 0; i < s.len; i++ {
		if backslashes && s[i] == `\\` && i + 1 < s.len && is_punct(s[i + 1]) {
			i++
		} else if s[i] == `&` {
			if end := entity_end(s, i) {
				out.write_string(html.unescape(s[i..end], all: true))
				i = end - 1
				continue
			}
		}
		out.write_u8(s[i])
	}
	return out.str()
}

// Emphasis: `*a*`, `**a**`, `***a***` and `~~a~~`, matched with the delimiter
// stack of CommonMark (https://spec.commonmark.org/0.31.2/#delimiter-stack).
module mdrender

import encoding.utf8

// Delimiter is a run of `*`, `_` or `~` that may open or close emphasis.
struct Delimiter {
	marker    u8
	size      int
	can_open  bool
	can_close bool
	piece     int // index of the piece of output that the run stands for
mut:
	left   int // characters not matched yet
	prev   int
	next   int
	opened []string // tags, innermost first
	closed []string // tags, innermost first
}

// InlineOutput holds the text around the delimiters until they are matched.
struct InlineOutput {
mut:
	pieces     []string
	delimiters []Delimiter
}

fn (mut o InlineOutput) add_delimiter(src string, start int, size int) {
	before := if start > 0 { rune_before(src, start) } else { ` ` }
	after := if start + size < src.len { rune_at(src, start + size) } else { ` ` }
	space_before, space_after := utf8.is_space(before), utf8.is_space(after)
	punct_before, punct_after := is_unicode_punct(before), is_unicode_punct(after)
	left_flanking := !space_after && (!punct_after || space_before || punct_before)
	right_flanking := !space_before && (!punct_before || space_after || punct_after)
	in_word := src[start] == `_`
	i := o.delimiters.len
	o.delimiters << Delimiter{
		marker:    src[start]
		size:      size
		left:      size
		can_open:  left_flanking && (!in_word || !right_flanking || punct_before)
		can_close: right_flanking && (!in_word || !left_flanking || punct_after)
		piece:     o.pieces.len
		prev:      i - 1
		next:      i + 1
	}
	o.pieces << ''
}

// finish matches the delimiters and returns the whole output. Without
// `with_tags`, the matched delimiters are only removed.
fn (mut o InlineOutput) finish(with_tags bool) string {
	mut all := o.delimiters.clone()
	// Below these indexes, no opener matches a closer of the same kind: they keep
	// the search linear.
	mut bottoms := map[int]int{}
	mut c := 0
	for c < all.len {
		closer := all[c]
		if !closer.can_close || closer.left == 0 {
			c = closer.next
			continue
		}
		kind := int(closer.marker) * 6 + closer.size % 3 * 2 + int(closer.can_open)
		bottom := bottoms[kind] or { -1 }
		mut p := closer.prev
		for p > bottom && !matches(all[p], closer) {
			p = all[p].prev
		}
		if p <= bottom {
			bottoms[kind] = closer.prev
			if !closer.can_open {
				unlink(mut all, c)
			}
			c = closer.next
			continue
		}
		size := if all[p].left >= 2 && closer.left >= 2 { 2 } else { 1 }
		tag := if closer.marker == `~` {
			'del'
		} else if size == 2 {
			'strong'
		} else {
			'em'
		}
		all[p].left -= size
		all[p].opened << '<${tag}>'
		all[c].left -= size
		all[c].closed << '</${tag}>'
		all[p].next = c
		all[c].prev = p
		if all[p].left == 0 {
			unlink(mut all, p)
		}
		if all[c].left == 0 {
			unlink(mut all, c)
			c = closer.next
		}
	}
	for d in all {
		rest := d.marker.repeat(d.left)
		o.pieces[d.piece] = if with_tags {
			d.closed.join('') + rest + d.opened.reverse().join('')
		} else {
			rest
		}
	}
	return o.pieces.join('')
}

fn matches(opener Delimiter, closer Delimiter) bool {
	if opener.marker != closer.marker || !opener.can_open {
		return false
	}
	if closer.marker == `~` {
		return true
	}
	return !((opener.can_close || closer.can_open) && closer.size % 3 != 0
		&& (opener.size + closer.size) % 3 == 0)
}

fn unlink(mut all []Delimiter, i int) {
	prev, next := all[i].prev, all[i].next
	if prev >= 0 {
		all[prev].next = next
	}
	if next < all.len {
		all[next].prev = prev
	}
}

fn rune_before(s string, end int) rune {
	mut start := end - 1
	for start > 0 && end - start < 4 && s[start] & 0xc0 == 0x80 {
		start--
	}
	return s[start..end].runes()[0]
}

// rune_at also reads a character cut short, unlike utf8.get_rune.
fn rune_at(s string, start int) rune {
	return s[start..int_min(start + 4, s.len)].runes()[0]
}

fn is_unicode_punct(r rune) bool {
	return if r < 0x80 { is_punct(u8(r)) } else { utf8.is_rune_global_punct(r) || is_symbol(r) }
}

// is_symbol covers the symbols of Latin-1 (`£`, `©`), then currencies, arrows,
// mathematics, drawings and emojis.
fn is_symbol(r rune) bool {
	return ((r >= 0xa1 && r <= 0xbf) || r in [rune(0xd7), 0xf7] || (r >= 0x20a0 && r <= 0x2bff)
		|| (r >= 0x1f000 && r <= 0x1faff)) && r != 0xad && !utf8.is_letter(r)
		&& !utf8.is_number(r)
}

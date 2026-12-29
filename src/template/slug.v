// Slugs: the last path segment of the pages Verne derives from a name, such
// as tag pages. The `slugify` filter and the code that writes those pages
// share this function, so a link built in a theme always finds its page.
module template

import encoding.utf8
import strings

// slugify turns a name into a lowercase URL path segment (`Été 2026` →
// `ete-2026`, `C++` → `cplusplus`), or '' when it has no letter or digit.
pub fn slugify(s string) string {
	runes := compose(s.runes().map(it.to_lower()))
	mut out := strings.new_builder(s.len)
	mut dash := false
	for i, r in runes {
		if r in [`-`, `_`] || utf8.is_space(r) {
			dash = out.len > 0
			continue
		}
		part := slug_part(runes, i, r)
		if part == '' {
			continue
		}
		if dash {
			out.write_u8(`-`)
			dash = false
		}
		out.write_string(part)
	}
	return out.str()
}

// compositions lists Cyrillic and Greek letters after the letter and the accent
// they can also be written with. Latin letters are not here: they lose their accent.
const compositions = [
	['\u0300', 'еѐиѝ'],
	['\u0301', 'гѓкќαάεέηήιίοόυύωώϊΐϋΰ'],
	['\u0304', 'иӣуӯ'],
	['\u0306', 'ийуўжӂ'],
	['\u0308', 'еёіїаӓжӝзӟиӥоӧуӱчӵыӹэӭιϊυϋ'],
]

// compose joins the accents that are characters of their own to the letter before
// them, so that both ways to write `й` lead to the same address.
fn compose(runes []rune) []rune {
	if !runes.any(is_combining_accent(it)) {
		return runes
	}
	mut out := []rune{cap: runes.len}
	for r in runes {
		if is_combining_accent(r) && out.len > 0 {
			if composed := composition(out.last(), r) {
				out[out.len - 1] = composed
				continue
			}
		}
		out << r
	}
	return out
}

fn composition(letter rune, accent rune) ?rune {
	for entry in compositions {
		if entry[0].runes()[0] != accent {
			continue
		}
		pairs := entry[1].runes()
		for i := 0; i < pairs.len; i += 2 {
			if pairs[i] == letter {
				return pairs[i + 1]
			}
		}
	}
	return none
}

// is_combining_accent reports whether `r` is an accent added to the letter before
// it, as some editors write them: `e` then U+0301 rather than `é`.
pub fn is_combining_accent(r rune) bool {
	return r >= 0x300 && r <= 0x36f
}

fn slug_part(runes []rune, i int, r rune) string {
	if (r >= `a` && r <= `z`) || (r >= `0` && r <= `9`) {
		return r.str()
	}
	if r in [`+`, `#`] {
		// Dropping these would give C, C++ and C# the same address.
		if !ends_a_name(runes, i) {
			return ''
		}
		return if r == `+` { 'plus' } else { 'sharp' }
	}
	if r < 0x80 || is_slug_noise(r) {
		return ''
	}
	return unaccented(r)
}

// ends_a_name reports whether the `+` or `#` at `i` belongs to a suffix, as in
// `C++` or `C# 12`, rather than to `a+b` or `#1`.
fn ends_a_name(runes []rune, i int) bool {
	mut before := i
	for before > 0 && runes[before - 1] in [`+`, `#`] {
		before--
	}
	mut after := i
	for after < runes.len && runes[after] in [`+`, `#`] {
		after++
	}
	return before > 0 && is_alnum(runes[before - 1])
		&& (after == runes.len || !utf8.is_letter(runes[after]))
}

fn is_alnum(r rune) bool {
	return utf8.is_letter(r) || utf8.is_number(r)
}

// is_slug_noise covers the non-ASCII characters that carry no name: Latin-1
// symbols but `µ`, combining accents, general punctuation up to arrows and shapes,
// variation selectors, byte order mark, replacement character and emoji.
fn is_slug_noise(r rune) bool {
	return (r >= 0x80 && r <= 0xbf && r != `µ`) || r in [rune(0xd7), 0xf7, 0xfeff, 0xfffd]
		|| is_combining_accent(r) || (r >= 0x2000 && r <= 0x2bff)
		|| (r >= 0xfe00 && r <= 0xfe0f) || (r >= 0x1f000 && r <= 0x1faff) || utf8.is_rune_global_punct(r)
}

// The letters of the Unicode block Latin Extended Additional, where each entry
// stands for a capital and its small letter: from U+1E00, then from U+1EA0.
const latin_additional = 'abbbcdddddeeeeefghhhhhiikkkllllmmmnnnnoooopprrrrssssstttt' +
	'uuuuuvvwwwwwxxyzzz'
const vietnamese = 'aaaaaaaaaaaaeeeeeeeeiioooooooooooouuuuuuuyyyy'

fn unaccented(r rune) string {
	if r >= 0x1e00 && r < 0x1e00 + 2 * latin_additional.len {
		return latin_additional[(int(r) - 0x1e00) / 2].ascii_str()
	}
	if r >= 0x1ea0 && r < 0x1ea0 + 2 * vietnamese.len {
		return vietnamese[(int(r) - 0x1ea0) / 2].ascii_str()
	}
	return match r {
		`à`, `á`, `â`, `ã`, `ä`, `å`, `ā`, `ă`, `ą`, `ǎ`, `ǟ`, `ǡ`, `ǻ`, `ȁ`, `ȃ`,
		`ȧ` {
			'a'
		}
		`æ`, `ǣ`, `ǽ` { 'ae' }
		`ç`, `ć`, `ĉ`, `ċ`, `č` { 'c' }
		`ď`, `đ`, `ð` { 'd' }
		`è`, `é`, `ê`, `ë`, `ē`, `ĕ`, `ė`, `ę`, `ě`, `ȅ`, `ȇ`, `ȩ` { 'e' }
		`ĝ`, `ğ`, `ġ`, `ģ`, `ǧ`, `ǵ` { 'g' }
		`ĥ`, `ħ`, `ȟ`, `ẖ` { 'h' }
		`ì`, `í`, `î`, `ï`, `ĩ`, `ī`, `ĭ`, `į`, `ı`, `ǐ`, `ȉ`, `ȋ` { 'i' }
		`ĵ`, `ǰ` { 'j' }
		`ķ`, `ǩ` { 'k' }
		`ĺ`, `ļ`, `ľ`, `ŀ`, `ł` { 'l' }
		`ñ`, `ń`, `ņ`, `ň`, `ǹ` { 'n' }
		`ò`, `ó`, `ô`, `õ`, `ö`, `ø`, `ō`, `ŏ`, `ő`, `ơ`, `ǒ`, `ǫ`, `ǭ`, `ȍ`, `ȏ`,
		`ȫ`, `ȭ`, `ȯ`, `ȱ`, `ǿ` {
			'o'
		}
		`œ` { 'oe' }
		`ŕ`, `ŗ`, `ř`, `ȑ`, `ȓ` { 'r' }
		`ś`, `ŝ`, `ş`, `š`, `ș` { 's' }
		`ß` { 'ss' }
		`ţ`, `ť`, `ŧ`, `ț`, `ẗ` { 't' }
		`þ` { 'th' }
		`ù`, `ú`, `û`, `ü`, `ũ`, `ū`, `ŭ`, `ů`, `ű`, `ų`, `ư`, `ǔ`, `ǖ`, `ǘ`, `ǚ`,
		`ǜ`, `ȕ`, `ȗ` {
			'u'
		}
		`ŵ`, `ẘ` { 'w' }
		`ý`, `ÿ`, `ŷ`, `ȳ`, `ẙ` { 'y' }
		`ź`, `ż`, `ž` { 'z' }
		else { r.str() }
	}
}

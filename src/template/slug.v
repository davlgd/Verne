// Slugs: the last path segment of the pages Verne derives from a name, such
// as tag pages. The `slugify` filter and the code that writes those pages
// share this function, so a link built in a theme always finds its page.
module template

import encoding.utf8
import strings

// slugify turns a name into a lowercase URL path segment (`Été 2026` →
// `ete-2026`, `C++` → `cplusplus`), or '' when it has no letter or digit.
pub fn slugify(s string) string {
	runes := compose(lowercase(s).runes())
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

// lowercase also covers accented letters, unlike string.to_lower, and gives the
// Greek sigma one form: `Σ` does not tell whether it ends a word, as `ς` does.
pub fn lowercase(s string) string {
	return s.runes().map(it.to_lower()).string().replace('ς', 'σ')
}

// compositions lists the Cyrillic, modern Greek and Japanese letters after the letter and the accent
// they can also be written with. Latin letters are not here: they lose their accent.
const compositions = [
	['\u0300', 'еѐиѝ'],
	['\u0301', 'гѓкќαάεέηήιίοόυύωώϊΐϋΰ'],
	['\u0304', 'иӣуӯ'],
	['\u0306', 'аӑеӗжӂийуў'],
	['\u030b', 'уӳ'],
	['\u030f', 'ѵѷ'],
	['\u0308', 'аӓеёжӝзӟиӥіїоӧуӱчӵыӹәӛөӫэӭιϊυϋ'],
	['\u3099',
		'うゔかがきぎくぐけげこごさざしじすずせぜそぞただちぢつづてでとどはばひびふぶへべほぼゝゞウヴカガキギクグケゲコゴサザシジスズセゼソゾタダチヂツヅテデトドハバヒビフブヘベホボワヷヰヸヱヹヲヺヽヾ'],
	['\u309a', 'はぱひぴふぷへぺほぽハパヒピフプヘペホポ'],
]

// is_decomposed reports whether a letter of `s` is written with several
// characters, as some editors and file systems do: `e` then U+0301 for `é`.
pub fn is_decomposed(s string) bool {
	return s.runes().any(is_combining_accent(it) || is_korean_part(it))
}

// compose joins the characters that make a single letter, so that both ways to
// write `й`, `が` or `한` lead to the same address.
fn compose(runes []rune) []rune {
	if !runes.any(is_combining_accent(it) || is_korean_part(it)) {
		return runes
	}
	mut out := []rune{cap: runes.len}
	for r in runes {
		if out.len > 0 {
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
	if is_korean_part(accent) {
		return korean_syllable(letter, accent)
	}
	if !is_combining_accent(accent) {
		return none
	}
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

fn is_combining_accent(r rune) bool {
	return (r >= 0x300 && r <= 0x36f) || r in [rune(0x3099), 0x309a]
}

fn is_korean_part(r rune) bool {
	return r >= 0x1100 && r <= 0x11ff
}

// korean_syllable applies the formula of the Unicode standard: a syllable is a
// first consonant (19 of them), a vowel (21) and maybe a last consonant (27).
fn korean_syllable(before rune, part rune) ?rune {
	first := int(before) - 0x1100
	vowel := int(part) - 0x1161
	if first >= 0 && first < 19 && vowel >= 0 && vowel < 21 {
		return rune(0xac00 + (first * 21 + vowel) * 28)
	}
	syllable := int(before) - 0xac00
	last := int(part) - 0x11a7
	if syllable >= 0 && syllable < 19 * 21 * 28 && syllable % 28 == 0 && last > 0 && last < 28 {
		return rune(int(before) + last)
	}
	return none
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
	for before > 0 && (runes[before - 1] in [`+`, `#`] || is_combining_accent(runes[before - 1])) {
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
// variation selectors, byte order mark, replacement character and emoji
// with their invisible tags.
fn is_slug_noise(r rune) bool {
	return (r >= 0x80 && r <= 0xbf && r != `µ`) || r in [rune(0xd7), 0xf7, 0xfeff, 0xfffd]
		|| is_combining_accent(r) || (r >= 0x2000 && r <= 0x2bff)
		|| (r >= 0xfe00 && r <= 0xfe0f) || (r >= 0x1f000 && r <= 0x1faff) || (r >= 0xe0000 && r <= 0xe007f) || utf8.is_rune_global_punct(r)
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

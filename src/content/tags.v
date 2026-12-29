// Tags: one spelling and one address per tag across the whole site.
module content

import template

// merge_tag_spellings gives every page the same spelling of a tag when pages
// only disagree on its case: the most used one, or the first in alphabetical
// order. `page.params.tags` keeps what the author wrote.
fn (mut s Site) merge_tag_spellings() {
	mut uses := map[string]int{}
	for p in s.pages {
		for t in p.tags {
			uses[t]++
		}
	}
	mut spellings := uses.keys()
	spellings.sort()
	mut chosen := map[string]string{}
	for t in spellings {
		key := lowercase(t)
		if current := chosen[key] {
			if uses[t] <= uses[current] {
				continue
			}
		}
		chosen[key] = t
	}
	for mut p in s.pages {
		mut tags := []string{cap: p.tags.len}
		for t in p.tags {
			tag := chosen[lowercase(t)] or { t }
			if tag !in tags {
				tags << tag
			}
		}
		p.tags = tags
	}
}

// lowercase also covers accented letters, unlike string.to_lower.
fn lowercase(s string) string {
	return s.runes().map(it.to_lower()).string()
}

// check_tag_slugs refuses tags that would be written over each other, or over
// the list of tags.
fn check_tag_slugs(buckets map[string][]&Page) ! {
	mut by_slug := map[string]string{}
	for tag, pages in buckets {
		slug := template.slugify(tag)
		if slug == '' {
			return error('${pages[0].source_path}: tag "${tag}" has no letter or digit to build its address from')
		}
		if other := by_slug[slug] {
			first := unsafe { buckets[other] }
			if has_combining_accent(tag) != has_combining_accent(other)
				&& !tag.is_ascii() && !other.is_ascii() {
				return error('tags "${other}" (${first[0].source_path}) and "${tag}" (${pages[0].source_path}) would both be written to /tags/${slug}/: their accents are not encoded the same way, copy one of them over the other')
			}
			return error('tags "${other}" (${first[0].source_path}) and "${tag}" (${pages[0].source_path}) would both be written to /tags/${slug}/: use the same spelling, or rename one of them')
		}
		by_slug[slug] = tag
	}
}

// has_combining_accent reports whether an accent of `s` is a character of its own,
// as some editors write it: `e` then U+0301 rather than `é`.
fn has_combining_accent(s string) bool {
	return s.runes().any(it >= 0x300 && it <= 0x36f)
}

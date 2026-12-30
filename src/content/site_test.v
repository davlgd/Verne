module content

import config
import highlight
import os
import template
import time
import yaml

fn test_template_adapter_site_exposes_basic_fields() {
	mut site := &Site{}
	site.cfg.title = 'My Blog'
	site.cfg.base_url = 'https://example.com/'
	site.cfg.locale = 'en-us'
	obj := site.as_template_object()
	title := obj.get('title') or { panic('no title') }
	assert template.to_string(title) == 'My Blog', template.to_string(title)
	lang := obj.get('language') or { panic('no language') }
	assert template.to_string(lang) == 'en', template.to_string(lang)
	code := obj.get('language_code') or { panic('no language_code') }
	assert template.to_string(code) == 'en-us', template.to_string(code)
}

fn test_objects_refuse_unknown_fields_and_know_the_empty_ones() {
	mut site := &Site{}
	page := &Page{
		source_path: '/site/content/posts/a.md'
	}
	objects := {
		'site':       site.as_template_object()
		'page':       page.as_template_object()
		'page.file':  file_to_template_object(page)
		'site.stats': stats_to_object(site.posts_stats)
	}
	for name, object in objects {
		assert object.name == name
		assert object.get('nope') == none, name
	}
	// A page without neighbours still has the fields: `{% if page.prev_in_section %}`.
	for field in ['prev_in_section', 'next_in_section'] {
		value := objects['page'].get(field) or { panic('no ${field}') }
		assert value is template.NoneValue, field
	}
}

fn test_link_section_neighbors_honours_summary() {
	// Build a tiny site with three pages whose dates would suggest one
	// ordering, while `summary` declares the opposite. The summary order
	// must win.
	a := &Page{
		section:       'chapter'
		base_filename: 'a'
		rel_permalink: '/chapter/a/'
		date:          time.unix(3000)
	}
	b := &Page{
		section:       'chapter'
		base_filename: 'b'
		rel_permalink: '/chapter/b/'
		date:          time.unix(2000)
	}
	c := &Page{
		section:       'chapter'
		base_filename: 'c'
		rel_permalink: '/chapter/c/'
		date:          time.unix(1000)
	}
	mut site := &Site{
		cfg: config.Config{
			summary: [
				config.SummaryEntry{
					title: 'First'
					url:   '/chapter/a/'
				},
				config.SummaryEntry{
					title: 'Second'
					url:   '/chapter/b/'
				},
				config.SummaryEntry{
					title: 'Third'
					url:   '/chapter/c/'
				},
			]
		}
	}
	site.sections['chapter'] = [a, b, c]
	site.link_section_neighbors()
	// a is first → no prev, next is b
	assert isnil(a.prev_in_section)
	assert !isnil(a.next_in_section) && a.next_in_section.rel_permalink == '/chapter/b/'
	// b is middle → prev is a, next is c
	assert !isnil(b.prev_in_section) && b.prev_in_section.rel_permalink == '/chapter/a/'
	assert !isnil(b.next_in_section) && b.next_in_section.rel_permalink == '/chapter/c/'
	// c is last → prev is b, no next
	assert !isnil(c.prev_in_section) && c.prev_in_section.rel_permalink == '/chapter/b/'
	assert isnil(c.next_in_section)
}

fn test_link_section_neighbors_honours_nested_summary_depth_first() {
	// Summary: A, [B with children B1, B2], C — flattened DFS = A, B, B1, B2, C.
	a := &Page{
		section:       'chapter'
		base_filename: 'a'
		rel_permalink: '/chapter/a/'
		date:          time.unix(1000)
	}
	b := &Page{
		section:       'chapter'
		base_filename: 'b'
		rel_permalink: '/chapter/b/'
		date:          time.unix(1000)
	}
	b1 := &Page{
		section:       'chapter'
		base_filename: 'b1'
		rel_permalink: '/chapter/b1/'
		date:          time.unix(1000)
	}
	b2 := &Page{
		section:       'chapter'
		base_filename: 'b2'
		rel_permalink: '/chapter/b2/'
		date:          time.unix(1000)
	}
	c := &Page{
		section:       'chapter'
		base_filename: 'c'
		rel_permalink: '/chapter/c/'
		date:          time.unix(1000)
	}
	mut site := &Site{
		cfg: config.Config{
			summary: [
				config.SummaryEntry{
					title:     'Header'
					is_header: true
				},
				config.SummaryEntry{
					title: 'A'
					url:   '/chapter/a/'
				},
				config.SummaryEntry{
					title:    'B'
					url:      '/chapter/b/'
					children: [
						config.SummaryEntry{
							title: 'B1'
							url:   '/chapter/b1/'
						},
						config.SummaryEntry{
							title: 'B2'
							url:   '/chapter/b2/'
						},
					]
				},
				config.SummaryEntry{
					title: 'C'
					url:   '/chapter/c/'
				},
			]
		}
	}
	site.sections['chapter'] = [c, b1, a, b2, b] // intentionally scrambled
	site.link_section_neighbors()
	assert isnil(a.prev_in_section) && a.next_in_section.rel_permalink == '/chapter/b/'
	assert b.prev_in_section.rel_permalink == '/chapter/a/' && b.next_in_section.rel_permalink == '/chapter/b1/'
	assert b1.prev_in_section.rel_permalink == '/chapter/b/' && b1.next_in_section.rel_permalink == '/chapter/b2/'
	assert b2.prev_in_section.rel_permalink == '/chapter/b1/' && b2.next_in_section.rel_permalink == '/chapter/c/'
	assert c.prev_in_section.rel_permalink == '/chapter/b2/' && isnil(c.next_in_section)
}

fn test_compute_edit_urls_substitutes_path() {
	mut site := &Site{
		cfg: config.Config{
			edit_url: 'https://example.com/edit/main/content/{path}'
		}
	}
	site.pages << &Page{
		rel_url: 'chapter/01-introduction.md'
	}
	site.pages << &Page{
		rel_url: '_index.md'
	}
	site.compute_edit_urls()
	assert site.pages[0].edit_url == 'https://example.com/edit/main/content/chapter/01-introduction.md'
	assert site.pages[1].edit_url == 'https://example.com/edit/main/content/_index.md'
}

fn test_compute_edit_urls_noop_when_unset() {
	mut site := &Site{}
	site.pages << &Page{
		rel_url: 'chapter/foo.md'
	}
	site.compute_edit_urls()
	assert site.pages[0].edit_url == ''
}

fn test_recent_posts_caps_at_default_and_flags_overflow() {
	// Build 7 posts with strictly increasing dates, scrambled in `pages`.
	// `compute_recent_posts` should sort newest-first and trim to 5.
	mut posts := []&Page{}
	for i in 0 .. 7 {
		posts << &Page{
			section:       'posts'
			rel_permalink: '/posts/p${i}/'
			date:          time.unix(1000 + i64(i) * 100)
		}
	}
	mut site := &Site{}
	site.compute_recent_posts(posts)
	assert site.recent_posts.len == 5
	assert site.has_more_posts
	// Newest first: p6, p5, p4, p3, p2.
	assert site.recent_posts[0].rel_permalink == '/posts/p6/'
	assert site.recent_posts[4].rel_permalink == '/posts/p2/'
}

fn test_recent_posts_no_overflow_when_under_limit() {
	mut posts := []&Page{}
	for i in 0 .. 3 {
		posts << &Page{
			section:       'posts'
			rel_permalink: '/posts/p${i}/'
			date:          time.unix(1000 + i64(i) * 100)
		}
	}
	mut site := &Site{}
	site.compute_recent_posts(posts)
	assert site.recent_posts.len == 3
	assert !site.has_more_posts
}

fn test_recent_posts_honours_param_override() {
	mut posts := []&Page{}
	for i in 0 .. 10 {
		posts << &Page{
			section:       'posts'
			rel_permalink: '/posts/p${i}/'
			date:          time.unix(1000 + i64(i) * 100)
		}
	}
	mut site := &Site{
		cfg: config.Config{
			params: {
				'recent_posts_limit': yaml.Value(i64(3))
			}
		}
	}
	site.compute_recent_posts(posts)
	assert site.recent_posts.len == 3
	assert site.has_more_posts
	assert site.recent_posts[0].rel_permalink == '/posts/p9/'
}

fn test_link_section_neighbors_falls_back_to_date_when_summary_empty() {
	// No summary → ascending date order: c (1000), b (2000), a (3000).
	a := &Page{
		section:       'chapter'
		base_filename: 'a'
		rel_permalink: '/chapter/a/'
		date:          time.unix(3000)
	}
	b := &Page{
		section:       'chapter'
		base_filename: 'b'
		rel_permalink: '/chapter/b/'
		date:          time.unix(2000)
	}
	c := &Page{
		section:       'chapter'
		base_filename: 'c'
		rel_permalink: '/chapter/c/'
		date:          time.unix(1000)
	}
	mut site := &Site{}
	site.sections['chapter'] = [a, b, c]
	site.link_section_neighbors()
	assert isnil(c.prev_in_section)
	assert !isnil(c.next_in_section) && c.next_in_section.rel_permalink == '/chapter/b/'
	assert !isnil(a.prev_in_section) && a.prev_in_section.rel_permalink == '/chapter/b/'
	assert isnil(a.next_in_section)
}

fn test_build_site_puts_every_code_block_in_its_page() {
	root := os.join_path(os.temp_dir(), 'verne-build-site-${os.getpid()}')
	defer {
		os.rmdir_all(root) or {}
	}
	os.mkdir_all(os.join_path(root, 'content', 'posts'))!
	for name in ['alpha', 'beta'] {
		os.write_file(os.join_path(root, 'content', 'posts', '${name}.md'), '---\ntitle: ${name}\n---\n\n```bash\n${name}code\n```\n')!
	}
	// The blocks of a page left out are forgotten, wherever it comes.
	for name in ['a', 'b', 'c'] {
		os.write_file(os.join_path(root, 'content', 'posts', '${name}.md'), '---\ndraft: true\n---\n\n```bash\n${name}\n```\n\n```sh\n${name}\n```\n')!
	}
	mut batch := &highlight.Batch{}
	mut walked := &Site{}
	walked.walk(os.join_path(root, 'content'), '', mut batch)!
	assert walked.drafts == 3 && batch.len() == 2
	site := build_site(config.Config{ root: root })!
	mut checked := 0
	for p in site.pages {
		if p.title !in ['alpha', 'beta'] {
			continue
		}
		other := if p.title == 'alpha' { 'beta' } else { 'alpha' }
		assert p.body_html.contains('${p.title}code')
		assert !p.body_html.contains('${other}code')
		assert !p.body_html.contains('\x00')
		checked++
	}
	assert checked == 2
}

fn test_the_pages_of_a_build_are_held_by_the_same_clock() {
	started := time.unix(1_000_000_000)
	mut site := Site{
		cfg:     config.Config{
			hold_future: true
		}
		started: started
	}
	assert site.is_published(&Page{ date: started })
	assert site.is_published(&Page{})
	assert site.scheduled == 0
	assert !site.is_published(&Page{ date: started.add_seconds(1) })
	assert site.scheduled == 1
}

fn test_build_site_replaces_nul_everywhere() {
	root := os.join_path(os.temp_dir(), 'verne-nul-site-${os.getpid()}')
	defer {
		os.rmdir_all(root) or {}
	}
	os.mkdir_all(os.join_path(root, 'content'))!
	os.write_file(os.join_path(root, 'content', 'a.md'), '---\ntitle: n\x00ul\n---\n\n## x\x00y\n\ntext \x00 end\n')!
	site := build_site(config.Config{ root: root })!
	page := site.pages.filter(it.base_filename == 'a')[0]
	for s in [page.title, page.body_md, page.body_html, page.toc, page.plain] {
		assert !s.contains('\x00')
		assert s.contains('\uFFFD')
	}
}

fn test_first_date_reads_the_first_key_set() {
	meta := {
		'published': yaml.Value('2026-04-12')
		'date':      yaml.Value('2020-01-01')
		'empty':     yaml.Value('')
	}
	assert first_date(meta, ['empty', 'published', 'date'])!.ymmdd() == '2026-04-12'
	assert first_date(meta, ['date'])!.year == 2020
	assert first_date(map[string]yaml.Value{}, ['date'])!.month == 0
}

fn test_first_date_accepts_dates_and_timestamps() {
	for text in ['2026-04-12', '2026-04-12T10:00:00Z', '2026-04-12T10:00:00+02:00',
		'2026-04-12 10:00:00'] {
		d := first_date({
			'date': yaml.Value(text)
		}, ['date'])!
		assert d.ymmdd() == '2026-04-12', text
	}
}

fn test_first_date_refuses_what_it_cannot_read() {
	for value in [yaml.Value('02/01/2026'), yaml.Value('2026-13-45'), yaml.Value('2026-02-30'),
		yaml.Value('2026-02-30T10:00:00Z'), yaml.Value('2026-04-12T25:00:00Z'),
		yaml.Value('2026-04-12 10:00'), yaml.Value('soon'), yaml.Value(i64(2026)),
		yaml.Value(yaml.Boolean{ value: true, text: 'true' }), yaml.Value([yaml.Value('2026-04-12')])] {
		first_date({
			'date': value
		}, ['date']) or {
			assert err.msg().contains('`date'), err.msg()
			continue
		}
		assert false, 'accepted ${value}'
	}
}

fn test_undated_posts_leave_stats_and_heatmap_alone() {
	dated := &Page{
		date: time.new(year: 2024, month: 3, day: 1)
	}
	undated := &Page{}
	for posts in [[undated, dated], [dated, undated]] {
		stats := compute_posts_stats(posts)
		assert stats.total_posts == 2
		assert stats.since_year == 2024
		assert stats.last_post_date.year == 2024
		assert compute_heatmap(posts).len == 1
	}
	assert compute_heatmap([undated, undated, dated])[0].intensity == 1.0
	assert compute_posts_stats([undated]).uptime_years == 0
	assert compute_heatmap([undated]).len == 0
}

fn tagged_site(tags ...[]string) &Site {
	mut site := &Site{
		cfg: config.Config{
			taxonomies: {
				'tag': 'tags'
			}
		}
	}
	for i, list in tags {
		site.pages << &Page{
			section:       'posts'
			base_filename: 'p${i}'
			source_path:   'p${i}.md'
			tags:          list
		}
	}
	site.merge_tag_spellings()
	return site
}

fn test_tags_that_differ_by_case_are_one_tag() {
	mut site := tagged_site(['Blog', 'Été'], ['blog', 'été'], ['blog', 'Blog'], ['Rust'])
	site.build_taxonomies()!
	site.compute_aggregates()
	// `Blog` and `blog` are used twice each: the first in order is kept.
	assert site.pages.map(it.tags) == [['Blog', 'Été'], ['Blog', 'Été'], ['Blog'], ['Rust']]
	buckets := unsafe { site.taxonomies['tags'] }
	assert buckets.keys() == ['Blog', 'Été', 'Rust']
	assert unsafe { buckets['Blog'] }.len == 3
	assert site.popular_tags.map('${it.name} ${it.count}') == ['Blog 3', 'Été 2', 'Rust 1']
}

fn test_a_final_sigma_is_the_same_letter() {
	mut site := tagged_site(['ΝΌΜΟΣ'], ['Νόμος'], ['Νόμος'])
	site.build_taxonomies()!
	assert site.pages.all(it.tags == ['Νόμος'])
	assert template.slugify('ΝΌΜΟΣ') == template.slugify('Νόμος')
}

fn test_the_most_used_spelling_wins() {
	site := tagged_site(['API'], ['Api'], ['Api'])
	assert site.pages.all(it.tags == ['Api'])
}

fn test_distinct_tags_never_share_an_address() {
	mut fine := tagged_site(['C', 'C++', 'C#', 'node.js', '日本'])
	fine.build_taxonomies()!
	assert unsafe { fine.taxonomies['tags'] }.len == 5
	for tags, want in {
		'web dev|web-dev':     '/tags/web-dev/'
		'Été|Ete':             '/tags/ete/'
		'E\u0301te\u0301|Ete': 'use the same spelling'
		'ok|!!!':              '"!!!"'
	} {
		mut site := tagged_site(tags.split('|'))
		site.build_taxonomies() or {
			assert err.msg().contains(want), err.msg()
			assert err.msg().contains('p0.md'), err.msg()
			continue
		}
		assert false, 'accepted ${tags}'
	}
}

fn test_tags_with_another_accent_encoding_get_a_clear_error() {
	for composed, decomposed in {
		'Été':      'E\u0301te\u0301'
		'Йога':     'И\u0306ога'
		'が':       'か\u3099'
		'한':       '\u1112\u1161\u11ab'
		'Qualité+': 'Qualite\u0301+'
	} {
		mut site := tagged_site([composed], [decomposed])
		site.build_taxonomies() or {
			assert err.msg().contains('not encoded the same way'), err.msg()
			continue
		}
		assert false, 'accepted both forms of ${composed}'
	}
}

fn test_scalar_text() {
	doc := yaml.parse('a: " Go "\nb: 2026\nc: 1.10\nd: On\ne: null\nf: [x]\n')!
	texts := doc.values().map(scalar_text(it) or { 'none' })
	assert texts == ['Go', '2026', '1.10', 'On', '', 'none']
}

fn test_jsonld_texts_that_look_like_a_boolean() {
	doc := yaml.parse('handle: On\ntagline: Yes\nauthor: {url: false}\ndefaultOgImage: no\n')!
	site := &Site{
		cfg: config.Config{
			base_url: 'https://a.b/'
			params:   doc
		}
	}
	home := &Page{
		is_home: true
	}
	jsonld := build_jsonld(home, site)
	assert jsonld.contains('"name":"On"'), jsonld
	assert jsonld.contains('"description":"Yes"'), jsonld
	assert !jsonld.contains('false'), jsonld
	post := build_jsonld(&Page{ section: 'posts' }, site)
	assert !post.contains('"image"'), post
}

fn test_footer_links_that_are_false_are_not_set() {
	cfg := config.Config{
		params: yaml.parse('socials: {github: no, gitlab: false, x: "https://x.com/a"}')!
	}
	assert compute_footer_socials(cfg).map(it.url) == ['https://x.com/a']
}

fn test_an_image_that_is_false_is_not_set() {
	site := &Site{
		cfg: config.Config{
			base_url: 'https://a.b/'
			params:   yaml.parse('defaultOgImage: /cover.png')!
		}
	}
	for front, want in {
		'ogImage: false':                   'https://a.b/cover.png'
		'ogImage: false\nimages: [/a.png]': 'https://a.b/a.png'
		'ogImage: /b.png':                  'https://a.b/b.png'
	} {
		jsonld := build_jsonld(&Page{ section: 'posts', params: yaml.parse(front)! }, site)
		assert jsonld.contains('"image":"${want}"'), jsonld
	}
}

fn test_jsonld_stays_inside_its_script() {
	title := '</script><b>'
	site := Site{
		cfg: config.Config{
			title: title
		}
	}
	for page in [Page{ is_home: true, title: title }, Page{ section: 'posts', title: title }] {
		jsonld := build_jsonld(&page, site)
		assert jsonld.contains(r'\u003c/script>\u003cb>') && !jsonld.contains('<'), jsonld
	}
}

fn test_feeds_of_pages_with_a_loose_permalink() {
	mut site := &Site{
		taxonomies: {
			'tags': {
				'Zig': []&Page{}
			}
		}
	}
	for address in ['tags/zig', '/tags/zig', '/tags/zig/', '/tags/zig2/'] {
		site.pages << &Page{
			rel_permalink: address
		}
	}
	site.compute_rss_urls()
	feed := '/tags/zig/index.xml'
	assert site.pages.map(it.rss_url) == [feed, feed, feed, '']
}

fn test_jsonld_params_that_are_false() {
	site := &Site{
		cfg: config.Config{
			params: yaml.parse('handle: h\ntagline: false\nauthor: {name: false}\n')!
		}
	}
	jsonld := build_jsonld(&Page{ is_home: true }, site)
	assert jsonld.contains('"name":"h"') && !jsonld.contains('false'), jsonld
}

fn test_jsonld_leaves_out_missing_dates() {
	mut post := &Page{
		section: 'posts'
		title:   'T'
	}
	assert !build_jsonld(post, &Site{}).contains('"date')
	post.date = time.new(year: 2026, month: 1, day: 2)
	post.last_mod = time.parse_iso8601('2026-03-04T01:00:00+02:00')!
	jsonld := build_jsonld(post, &Site{})
	assert jsonld.contains('"datePublished":"2026-01-02T00:00:00Z"'), jsonld
	assert jsonld.contains('"dateModified":"2026-03-03T23:00:00Z"'), jsonld
}

fn test_a_dated_permalink_needs_a_date() {
	page := &Page{
		base_filename: 'p'
		source_path:   'p.md'
	}
	assert apply_permalink_pattern('/x/:slug/', page)! == '/x/p/'
	for pattern in ['/:year/:slug/', '/:month/:slug/', '/:day/:slug/'] {
		apply_permalink_pattern(pattern, page) or {
			assert err.msg().contains('p.md'), err.msg()
			continue
		}
		assert false, 'accepted ${pattern}'
	}
}

fn test_yaml_scalars_in_templates() {
	m := yaml_to_template_map(yaml.parse('off: no\nratio: 1.10\nname: Yes\n')!)
	assert m['off'] or { template.Value('') } == template.Value(false)
	assert m['name'] or { template.Value('') } == template.Value(true)
	assert m['ratio'] or { template.Value('') } == template.Value(template.Decimal{
		text: '1.10'
	})
}

fn test_words_are_counted_without_the_markup() {
	root := os.join_path(os.temp_dir(), 'verne-words-${os.getpid()}')
	defer {
		os.rmdir_all(root) or {}
	}
	os.mkdir_all(os.join_path(root, 'content'))!
	body := 'word '.repeat(596) + '\n\n---\n\n| a | b |\n| --- | --- |\n| *c* | <b>d</b> |\n'
	os.write_file(os.join_path(root, 'content', 'a.md'), '---\ntitle: t\n---\n\n${body}')!
	site := build_site(config.Config{ root: root })!
	page := site.pages.filter(it.base_filename == 'a')[0]
	assert page.word_count == 600
	assert page.reading_time == 3
}

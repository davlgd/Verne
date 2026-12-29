module render

import config
import content
import os
import time
import yaml

fn test_summary_html_stops_after_two_paragraphs() {
	assert summary_html('<p>a</p>\n<p>b</p>\n<p>c</p>\n') == '<p>a</p>\n<p>b</p>'
	assert summary_html('<p>a</p>\n') == '<p>a</p>\n'
	assert summary_html('') == ''
}

fn test_summary_html_never_cuts_a_list() {
	list := '<ol start="2">\n<li>\n<p>b</p>\n<ul>\n<li>c</li>\n</ul>\n</li>\n<li>\n<p>d</p>\n</li>\n</ol>'
	assert summary_html('<p>a</p>\n${list}\n<p>e</p>\n') == '<p>a</p>\n${list}'
	assert summary_html('<p>a</p>\n<ul>\n<li><p>unclosed</p>') == '<p>a</p>\n<ul>\n<li><p>unclosed</p>'
}

fn test_summary_html_is_linear() {
	step := '<li>\n<p>a</p>\n<ul>\n<li>b</li>\n</ul>\n</li>\n'
	list := '<ol>\n${step.repeat(50_000)}</ol>'
	watch := time.new_stopwatch()
	assert summary_html('<p>a</p>\n${list}\n<p>e</p>\n') == '<p>a</p>\n${list}'
	assert watch.elapsed().seconds() < 5
}

fn test_encode_non_ascii() {
	assert encode_non_ascii('https://a.b/tags/日/?q=1') == 'https://a.b/tags/%E6%97%A5/?q=1'
	assert encode_non_ascii('https://a.b/c d/') == 'https://a.b/c d/'
	assert encode_non_ascii('https://café.fr/é') == 'https://café.fr/%C3%A9'
	assert encode_non_ascii('https://café.fr') == 'https://café.fr'
}

fn test_summary_html_never_cuts_a_quote() {
	quote := '<blockquote role="note">\n<p class="callout-badge">Note</p>\n<p>a</p>\n</blockquote>'
	assert summary_html('${quote}\n<p>b</p>\n') == quote
}

fn test_summary_html_never_cuts_a_raw_container() {
	for tag in ['div', 'details', 'section', 'form', 'DIV'] {
		whole := '<${tag} class="x">\n<p>a</p>\n<p>b</p>\n</${tag}>'
		assert summary_html('${whole}\n<p>c</p>\n') == whole
	}
}

fn test_summary_html_reads_tags_as_browsers_do() {
	for whole in ['<div>\n<p>a</p>\n<p>b</p>\n</div >', '<p>a</p>\n<p>b</p\n>',
		'</div>\n<div>\n<p>a</p>\n<p>b</p>\n</div>', '<div\tclass="x">\n<p>a</p>\n<p>b</p>\n</div>'] {
		assert summary_html('${whole}\n<p>c</p>\n') == whole
	}
}

fn test_summary_html_ignores_comments() {
	for comment in ['<!-- <p>a</p><p>b</p> -->', '<!-- <div> -->', '<!-- </div> -->'] {
		start := '${comment}\n<p>c</p>\n<p>d</p>'
		assert summary_html('${start}\n<p>e</p>\n') == start
	}
	assert summary_html('<p>a</p><!-- <p>b</p>') == '<p>a</p><!-- <p>b</p>'
}

fn write_site(root string, posts map[string]string) {
	os.rmdir_all(root) or {}
	templates := 'themes/t/templates'
	mut files := {
		'themes/t/assets/css/fonts.css':     ''
		'themes/t/assets/css/style.css':     ''
		'themes/t/assets/js/app.js':         ''
		'${templates}/index.html':           'home'
		'${templates}/_default/single.html': '{% for t in page.tags %}<a href="/tags/{{ t | slugify }}/">{{ t }}</a>{% endfor %}'
		'${templates}/_default/term.html':   '{{ page.term }}:{{ page.pages | length }}'
	}
	for name, front in posts {
		files['content/posts/${name}.md'] = '---\ntitle: ${name}\n${front}---\nx\n'
	}
	for path, text in files {
		full := os.join_path(root, path)
		os.mkdir_all(os.dir(full)) or { panic(err) }
		os.write_file(full, text) or { panic(err) }
	}
}

fn build(root string, base_url string) ! {
	cfg := config.Config{
		root:       root
		theme:      't'
		base_url:   base_url
		taxonomies: {
			'tag': 'tags'
		}
	}
	mut r := new(cfg, content.build_site(cfg)!)!
	r.build()!
}

fn test_tag_links_pages_feeds_and_sitemap_agree() {
	root := os.join_path(os.temp_dir(), 'verne-extras-${os.getpid()}')
	defer {
		os.rmdir_all(root) or {}
	}
	write_site(root, {
		'a':   'tags:\n  - Blog\n  - C++\n  - node.js\n'
		'b':   'tags:\n  - blog\n  - 日本\n'
		'été': ''
	})
	build(root, 'https://example.com/')!
	public := os.join_path(root, 'public')
	read := fn [public] (path string) string {
		return os.read_file(os.join_path(public, path)) or { panic(err) }
	}
	assert read('tags/blog/index.html') == 'Blog:2'
	assert read('posts/a/index.html') == '<a href="/tags/blog/">Blog</a><a href="/tags/cplusplus/">C++</a><a href="/tags/nodejs/">node.js</a>'
	assert read('tags/blog/index.xml').count('<item>') == 2
	sitemap := read('sitemap.xml')
	tags_feed := read('tags/index.xml')
	// The guid stays raw: feed readers would take a new one for a new post.
	assert sitemap.contains('<loc>https://example.com/posts/%C3%A9t%C3%A9/</loc>')
	feed := read('posts/index.xml')
	assert feed.contains('<link>https://example.com/posts/%C3%A9t%C3%A9/</link>'), feed
	assert feed.contains('<guid>https://example.com/posts/été/</guid>'), feed
	mut dirs := os.ls(os.join_path(public, 'tags'))!.filter(!it.ends_with('.xml'))
	dirs.sort()
	assert dirs == ['blog', 'cplusplus', 'nodejs', '日本']
	for dir in dirs {
		url := encode_non_ascii('https://example.com/tags/${dir}/')
		assert sitemap.contains('<loc>${url}</loc>'), dir
		assert tags_feed.contains('<link>${url}</link>'), dir
		assert read('tags/${dir}/index.xml').contains('<link>${url}</link>'), dir
	}

	build(root, 'https://example.com/café/')!
	for path in ['sitemap.xml', 'robots.txt', 'index.xml', 'posts/index.xml', 'tags/index.xml',
		'tags/blog/index.xml'] {
		// Only the guids stay raw.
		text := read(path).split_into_lines().filter(!it.contains('<guid>')).join('\n')
		assert text.contains('https://example.com/caf%C3%A9/'), path
		assert !text.contains('example.com/café/'), path
	}
	assert read('tags/index.xml').contains('<guid>https://example.com/café/tags/blog/</guid>')

	write_site(root, {
		'bad': 'date: 02/01/2026\n'
	})
	build(root, 'https://example.com/') or {
		assert err.msg().contains('bad.md'), err.msg()
		return
	}
	assert false, 'accepted an invalid date'
}

fn test_build_site_applies_date_and_tag_rules() {
	root := os.join_path(os.temp_dir(), 'verne-rules-${os.getpid()}')
	defer {
		os.rmdir_all(root) or {}
	}
	cfg := config.Config{
		root:       root
		permalinks: {
			'posts': '/:year/:slug/'
		}
		taxonomies: {
			'tag': 'tags'
		}
	}
	// The index of a section needs no date, whatever the permalink of its pages.
	write_site(root, {
		'_index': ''
		'a':      'date: 2026-01-02\ntags:\n  - Blog\n'
		'none':   'date: 2026-01-02\ntags:\n'
		'empty':  'date: 2026-01-02\ntags: []\n'
		'spaced': 'date: 2026-01-02\ntags: [ ]\n'
		'b':      'date: 2026-01-03\ntags:\n  - blog\n'
	})
	site := content.build_site(cfg)!
	b := site.pages.filter(it.title == 'b')[0]
	assert b.rel_permalink == '/2026/b/'
	assert b.tags == ['Blog']
	assert b.params['tags'] or { yaml.Value('') } == yaml.Value([yaml.Value('blog')])
	assert site.pages.any(it.rel_permalink == '/posts/')

	for front, want in {
		'':                                     'needs a date'
		'date: 2026-01-02\ntags:\n  - 1.10\n':  'a tag without quotes'
		'tags:\n- go\ndate: 02/01/2026\n':      'not a valid date'
		'date: 2026-01-02\ntags:\n  - null\n':  'a tag is empty'
		'date: 2026-01-02\ntags:\n  - #foo\n':  'a tag is empty'
		'date: 2026-01-02\ntags: [go, rust]\n': '`tags` must be a list'
		'date: 2026-01-02\ntags: go\n':         '`tags` must be a list'
	} {
		write_site(root, {
			'bad': front
		})
		content.build_site(cfg) or {
			assert err.msg().contains('bad.md') && err.msg().contains(want), err.msg()
			continue
		}
		assert false, 'accepted ${front}'
	}
}

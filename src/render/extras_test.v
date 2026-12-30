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

fn test_feeds_and_sitemap_dates() {
	root := os.join_path(os.temp_dir(), 'verne-dates-${os.getpid()}')
	defer {
		os.rmdir_all(root) or {}
	}
	read := fn [root] (path string) string {
		return os.read_file(os.join_path(root, 'public', path)) or { panic(err) }
	}
	// Tag `a` has its last publication and its last change on two pages.
	write_site(root, {
		'changed': 'date: 2026-01-01\nlastmod: 2026-03-04T01:00:00+02:00\ntags:\n  - a\n'
		'offset':  'date: 2026-01-02T01:30:00+02:00\ntags:\n  - a\n'
		'undated': 'lastmod: 2026-02-01 08:00:00\n'
		'sameday': 'date: 2025-04-12T10:00:00Z\nlastmod: 2025-04-12\n'
		'without': 'tags:\n  - b\n'
		'old':     'date: 1965-03-04\ntags:\n  - c\n'
	})
	build(root, 'https://example.com/')!

	sitemap := read('sitemap.xml')
	for path, want in {
		'posts/changed': '2026-03-03T23:00:00Z'
		'posts/offset':  '2026-01-01T23:30:00Z'
		'posts/undated': '2026-02-01T08:00:00Z'
		'posts/sameday': '2025-04-12T10:00:00Z'
		'posts/without': ''
		'posts/old':     '1965-03-04T00:00:00Z'
		'tags/c':        '1965-03-04T00:00:00Z'
		'tags/a':        '2026-03-03T23:00:00Z'
		'tags/b':        ''
		'tags':          '2026-03-03T23:00:00Z'
	} {
		entry := sitemap.all_after('/${path}/</loc>').all_before('</url>').trim_space()
		assert entry == if want == '' { '' } else { '<lastmod>${want}</lastmod>' }, path
	}
	for path, count in {
		'index.xml':       4
		'posts/index.xml': 4
		'tags/index.xml':  2
	} {
		feed := read(path)
		assert feed.count('<pubDate>') == count, feed
		assert feed.contains('<pubDate>Thu, 04 Mar 1965 00:00:00 +0000</pubDate>'), feed
		assert feed.contains('<pubDate>Thu, 01 Jan 2026 23:30:00 +0000</pubDate>'), feed
		assert feed.contains('<lastBuildDate>Tue, 03 Mar 2026 23:00:00 +0000</lastBuildDate>'), feed
	}
	assert !read('tags/b/index.xml').contains('Date>')

	write_site(root, {
		'bad': 'lastmod: soon\n'
	})
	content.build_site(config.Config{ root: root }) or {
		assert err.msg().contains('bad.md') && err.msg().contains('`lastmod: soon`'), err.msg()
		return
	}
	assert false, 'accepted an invalid lastmod'
}

fn test_a_feed_only_describes_the_pages_it_lists() {
	root := os.join_path(os.temp_dir(), 'verne-feed-${os.getpid()}')
	defer {
		os.rmdir_all(root) or {}
	}
	// `offset` was published before `last`, although its hour is later as written.
	mut posts := {
		'old':    'date: 2025-01-01\nlastmod: 2026-12-01\n'
		'offset': 'date: 2026-01-20T01:30:00+02:00\n'
		'last':   'date: 2026-01-20\n'
	}
	for day in 10 .. 28 {
		posts['p${day}'] = 'date: 2025-12-${day}\n'
	}
	write_site(root, posts)
	build(root, 'https://example.com/')!
	feed := os.read_file(os.join_path(root, 'public', 'index.xml'))!
	assert feed.count('<item>') == 20 && !feed.contains('/posts/old/')
	assert feed.contains('<lastBuildDate>Tue, 20 Jan 2026 00:00:00 +0000</lastBuildDate>'), feed
	last := feed.index('<link>https://example.com/posts/last/') or { panic('no last') }
	offset := feed.index('<link>https://example.com/posts/offset/') or { panic('no offset') }
	assert last < offset
}

fn test_date_aliases_come_before_date() {
	root := os.join_path(os.temp_dir(), 'verne-aliases-${os.getpid()}')
	defer {
		os.rmdir_all(root) or {}
	}
	write_site(root, {
		'both': 'date: 2020-01-01\npubDatetime: 2026-04-12\n'
		'date': 'date: 2025-01-01\n'
	})
	site := content.build_site(config.Config{
		root:            root
		frontmatter_map: {
			'date': ['pubDatetime']
		}
	})!
	for title, want in {
		'both': '2026-04-12'
		'date': '2025-01-01'
	} {
		assert site.pages.filter(it.title == title)[0].date.ymmdd() == want, title
	}
}

fn test_offsets_only_move_the_dates_that_programs_read() {
	root := os.join_path(os.temp_dir(), 'verne-offset-${os.getpid()}')
	defer {
		os.rmdir_all(root) or {}
	}
	write_site(root, {
		'p': 'date: 2026-01-02T01:30:00+02:00\nlastmod: 2026-02-03\n'
		'q': 'lastmod: 2026-02-03\n'
	})
	theme := os.join_path(root, 'themes', 't', 'templates', '_default')
	os.write_file(os.join_path(theme, 'single.html'), '{{ page.date | format_date("Jan 2") }}|{{ page.lastmod | format_date("Jan 2") }}|{{ page.jsonld | safe }}')!
	build(root, 'https://example.com/')!
	read := fn [root] (name string) string {
		return os.read_file(os.join_path(root, 'public', 'posts', name, 'index.html')) or { '' }
	}
	assert read('p').starts_with('Jan 2|Feb 3|'), read('p')
	assert read('p').contains('"datePublished":"2026-01-01T23:30:00Z"')
	assert !read('q').contains('datePublished')
	assert read('q').contains('"dateModified":"2026-02-03T00:00:00Z"'), read('q')

	os.rm(os.join_path(root, 'content', 'posts', 'q.md'))!
	site := content.build_site(config.Config{
		root:       root
		permalinks: {
			'posts': '/:year/:month/:day/:slug/'
		}
	})!
	assert site.pages.any(it.rel_permalink == '/2026/01/02/p/')
}

fn make_renderer(cfg config.Config) !&Renderer {
	return new(cfg, content.build_site(cfg)!)!
}

fn test_pages_never_overwrite_each_other() {
	root := os.join_path(os.temp_dir(), 'verne-unique-${os.getpid()}')
	defer {
		os.rmdir_all(root) or {}
	}
	kept := os.join_path(root, 'public', 'kept.html')
	for paths, want in {
		'x.md x/_index.md':               'would both be written to /x/: rename one of them'
		'dated.md dated/_index.md':       'would both be written to /dated/: rename one of them'
		'dated/a.md dated/b.md':          'add `:slug` to the `permalinks` pattern of `dated`'
		'top/a.md top/_index.md':         'would both be written to /top/: add `:slug`'
		'flat/a.md flat2/a.md':           'would both be written to /a/: rename one of them'
		'flat/a.md flat3/a.md':           'would both be written to /a/: rename one of them'
		'x/a.md bare/a.md':               'would both be written to /x/a/: rename one of them'
		'posts/t.md bare2/blog.md':       'the page of the tag "Blog", written to /tags/blog/'
		'Foo.md foo/_index.md':           'which some disks mix up: rename one of them'
		'home/a.md':                      'a.md and the home page would both be written to /: add `:slug`'
		'posts/t.md tags/_index.md':      'would be replaced by the list of tags, written to /tags/'
		'posts/t.md tags/blog/_index.md': 'would be replaced by the page of the tag "Blog", written to /tags/blog/'
		'posts/t.md tags/Blog.md':        'as some disks mix up /tags/Blog/ and /tags/blog/'
		'posts/t.md tags/λόγος.md':       'as some disks mix up /tags/λόγος/ and /tags/λόγοσ/'
	} {
		write_site(root, {})
		os.write_file(os.join_path(root, 'themes/t/templates/_default/terms.html'), 'terms')!
		os.mkdir_all(os.dir(kept))!
		os.write_file(kept, '')!
		for path in paths.split(' ') {
			full := os.join_path(root, 'content', path)
			os.mkdir_all(os.dir(full))!
			os.write_file(full, '---\ntitle: t\ndate: 2026-01-01\ntags: [Blog, λόγος]\n---\n')!
		}
		cfg := config.Config{
			root:       root
			theme:      't'
			permalinks: {
				'dated': '/:year/'
				'top':   '/top/'
				'home':  '//'
				'flat':  '/:slug/'
				'flat2': '/:filename/'
				'flat3': '/:contentbasename/'
				'bare':  'x//:slug'
				'bare2': 'tags/:slug'
			}
			taxonomies: {
				'tag': 'tags'
			}
		}
		make_renderer(cfg) or {
			assert err.msg().contains(want), err.msg()
			for path in paths.split(' ').filter(it != 'posts/t.md') {
				assert err.msg().contains(path), err.msg()
			}
			assert os.exists(kept), 'the previous build is lost'
			continue
		}
		assert false, 'accepted ${paths}'
	}
}

fn test_announced_feeds_exist() {
	root := os.join_path(os.temp_dir(), 'verne-announced-${os.getpid()}')
	defer {
		os.rmdir_all(root) or {}
	}
	public := os.join_path(root, 'public')
	// The pages of the tags are generated, then written by hand.
	for tags in ['generated', 'by hand', 'none'] {
		write_site(root, {
			'a': 'tags: [Zig lang]\n'
		})
		for path, text in {
			'themes/t/templates/index.html':           '{{ page.has_rss }} {{ page.rss_url }}'
			'themes/t/templates/_default/list.html':   '{{ page.has_rss }} {{ page.rss_url }}'
			'themes/t/templates/_default/single.html': '{{ page.has_rss }} {{ page.rss_url }}'
			'themes/t/templates/_default/term.html':   '{{ page.has_rss }} {{ page.rss_url }}'
			'themes/t/templates/_default/terms.html':  '{{ page.has_rss }} {{ page.rss_url }}'
			'content/posts/_index.md':                 '---\ntitle: Posts\n---\n'
			'content/posts/old/_index.md':             '---\ntitle: Old\n---\n'
			'content/notes/_index.md':                 '---\ntitle: Notes\n---\n'
			'content/notes/n.md':                      '---\ntitle: N\n---\n'
		} {
			full := os.join_path(root, path)
			os.mkdir_all(os.dir(full))!
			os.write_file(full, text)!
		}
		if tags == 'by hand' {
			for template in ['term', 'terms'] {
				os.rm(os.join_path(root, 'themes/t/templates/_default/${template}.html'))!
			}
			os.mkdir_all(os.join_path(root, 'content/tags'))!
			os.write_file(os.join_path(root, 'content/tags/_index.md'), '---\ntitle: Tags\n---\n')!
			os.write_file(os.join_path(root, 'content/tags/zig-lang.md'), '---\ntitle: Zig\n---\n')!
		}
		if tags == 'none' {
			os.rm(os.join_path(root, 'content/posts/a.md'))!
			os.mkdir_all(os.join_path(root, 'content/tags'))!
			os.write_file(os.join_path(root, 'content/tags/_index.md'), '---\ntitle: Tags\n---\n')!
		}
		build(root, 'https://example.com/')!
		mut want := {
			'':          '/index.xml'
			'posts':     ''
			'posts/old': ''
			'notes':     ''
			'notes/n':   ''
			'tags':      ''
		}
		if tags != 'none' {
			want['posts'] = '/posts/index.xml'
			want['posts/a'] = ''
			want['tags'] = '/tags/index.xml'
			want['tags/zig-lang'] = '/tags/zig-lang/index.xml'
		}
		for path, feed in want {
			got := os.read_file(os.join_path(public, path, 'index.html'))!
			assert got == '${feed != ''} ${feed}', '/${path}'
			assert feed == '' || os.exists(public + feed), feed
		}
	}
}

fn test_static_files_of_the_site_replace_those_of_the_theme() {
	root := os.join_path(os.temp_dir(), 'verne-static-${os.getpid()}')
	defer {
		os.rmdir_all(root) or {}
	}
	write_site(root, {
		'a':   'tags: [t]\n'
		'Big': ''
	})
	for path, text in {
		'themes/t/static/img/a.svg': 'theme'
		'themes/t/static/img/b.svg': 'theme'
		'static/img/a.svg':          'site'
		'static/c.svg':              'site'
	} {
		full := os.join_path(root, path)
		os.mkdir_all(os.dir(full))!
		os.write_file(full, text)!
	}
	// A package manager may install the files of a theme read-only.
	os.chmod(os.join_path(root, 'themes/t/static/img/a.svg'), 0o444)!
	build(root, 'https://example.com/')!
	for path, want in {
		'img/a.svg': 'site'
		'img/b.svg': 'theme'
		'c.svg':     'site'
	} {
		assert os.read_file(os.join_path(root, 'public', path))! == want, path
	}

	// A file and a directory with the same name. The second one is in the way.
	for paths, want in {
		'static/x/ themes/t/static/x':         'static/x`: the site also has a file at `/x`'
		'static/y themes/t/static/y/':         'static/y`: the site also has a directory at `/y`'
		'static/img/z themes/t/static/img/z/': 'static/img/z`: the site also has a directory at `/img/z`'
		'static/Posts':                        'static/Posts`: the site also has a directory at `/posts`, and some disks mix up the two names'
		'static/W themes/t/static/w/':         'static/W`: the site also has a directory at `/w`, and some disks mix up the two names'
		'static/posts':                        'static/posts`: the site also has a directory at `/posts`'
		'static/posts/a':                      'static/posts/a`: the site also has a directory at `/posts/a`'
		'static/posts/index.xml/':             'static/posts/index.xml`: the site also has a file at `/posts/index.xml`'
		'static/posts/a/index.html/':          'static/posts/a/index.html`: the site also has a file at `/posts/a/index.html`'
		'static/posts/a/index.html.md/':       'static/posts/a/index.html.md`: the site also has a file at `/posts/a/index.html.md`'
		'static/tags':                         'static/tags`: the site also has a directory at `/tags`'
		'static/tags/t/index.html/':           'static/tags/t/index.html`: the site also has a file at `/tags/t/index.html`'
		'static/posts/big':                    'static/posts/big`: the site also has a directory at `/posts/Big`, and some disks mix up the two names'
		'static/robots.txt/':                  'static/robots.txt`: the site also has a file at `/robots.txt`'
		'static/llms.txt/':                    'static/llms.txt`: the site also has a file at `/llms.txt`'
		'static/llms-full.txt/':               'static/llms-full.txt`: the site also has a file at `/llms-full.txt`'
		'static/js':                           'static/js`: the site also has a directory at `/js`'
		'static/css':                          'static/css`: the site also has a directory at `/css`'
		'static/index.html/':                  'static/index.html`: the site also has a file at `/index.html`'
		'static/index.xml/':                   'static/index.xml`: the site also has a file at `/index.xml`'
		'static/sitemap.xml/':                 'static/sitemap.xml`: the site also has a file at `/sitemap.xml`'
	} {
		for path in paths.fields() {
			full := os.join_path(root, path)
			if path.ends_with('/') {
				os.mkdir_all(full)!
			} else {
				os.mkdir_all(os.dir(full))!
				os.write_file(full, '')!
			}
		}
		mut message := ''
		build(root, 'https://example.com/') or { message = err.msg() }
		assert message.ends_with(want), '${paths}: ${message}'
		assert os.exists(os.join_path(root, 'public/c.svg')), 'the previous build must stay'
		for path in paths.fields() {
			full := os.join_path(root, path.trim_right('/'))
			if os.is_dir(full) { os.rmdir(full)! } else { os.rm(full)! }
		}
	}
	// These names are free: the theme has no 404 page, and the bundles have a hash.
	os.mkdir_all(os.join_path(root, 'static/404.html'))!
	os.mkdir_all(os.join_path(root, 'static/js/app.js'))!
	build(root, 'https://example.com/')!
	os.write_file(os.join_path(root, 'themes/t/templates/404.html'), 'lost')!
	mut message := ''
	build(root, 'https://example.com/') or { message = err.msg() }
	assert message.ends_with('static/404.html`: the site also has a file at `/404.html`'), message
	os.rm(os.join_path(root, 'themes/t/templates/404.html'))!

	for name in ['robots.txt', 'llms.txt', 'llms-full.txt', 'posts/a/index.html.md'] {
		os.mkdir_all(os.join_path(root, 'static', name))!
	}
	cfg := config.Config{
		root:          root
		theme:         't'
		enable_robots: false
		llms_enabled:  false
	}
	mut without := new(cfg, content.build_site(cfg)!)!
	without.build()!
}

fn test_a_page_cannot_have_the_address_of_a_generated_file() {
	root := os.join_path(os.temp_dir(), 'verne-generated-${os.getpid()}')
	defer {
		os.rmdir_all(root) or {}
	}
	write_site(root, {
		'a': ''
	})
	build(root, 'https://example.com/')!
	// The site has no `content/_index.md`: its home page comes after the others.
	for name, clash in {
		'llms.txt':           '/llms.txt/`, but the site also has a file at `/llms.txt`'
		'sitemap.xml':        '/sitemap.xml/`, but the site also has a file at `/sitemap.xml`'
		'posts/index.xml':    '/posts/index.xml/`, but the site also has a file at `/posts/index.xml`'
		'index.html':         '/index.html/`, but the site also has a file at `/index.html`'
		'LLMS.txt':           '/LLMS.txt/`, but the site also has a file at `/llms.txt`, and some disks mix up the two names'
		'posts/a/index.html': '/posts/a/index.html/`, but the site also has a file at `/posts/a/index.html`'
	} {
		page := os.join_path(root, 'content', name + '.md')
		os.mkdir_all(os.dir(page))!
		os.write_file(page, '---\ntitle: x\n---\n')!
		mut message := ''
		build(root, 'https://example.com/') or { message = err.msg() }
		assert message.ends_with('content/${name}.md would be written under `${clash}: move it to another address'), message
		assert os.exists(os.join_path(root, 'public/posts/a/index.html')), 'the previous build must stay'
		os.rm(page)!
	}
}

fn test_the_page_at_fault_does_not_depend_on_the_order() {
	for reversed in [false, true] {
		mut pages := [
			['posts/a/index.html', 'content/a.md'],
			['posts/a/index.html/index.html', 'content/odd.md'],
		]
		if reversed {
			pages.reverse_in_place()
		}
		mut output := map[string]Reserved{}
		mut message := ''
		for page in pages {
			reserve_file(mut output, page[0], page[1]) or { message = err.msg() }
		}
		assert message.starts_with('render: content/odd.md would be written under `/posts/a/index.html/`'), message
	}
}

fn test_drafts_and_scheduled_pages() {
	root := os.join_path(os.temp_dir(), 'verne-drafts-${os.getpid()}')
	defer {
		os.rmdir_all(root) or {}
	}
	in_an_hour := time.utc().add(time.hour).format_ss() + 'Z'
	an_hour_ago := time.utc().add(-time.hour).format_ss() + 'Z'
	write_site(root, {
		'_index': 'draft: true\n'
		'out':    'date: 2026-01-01\ndraft: false\n'
		'wip':    'date: 2026-01-01\ndraft: true\ntags: [secret]\n'
		'later':  'date: ${in_an_hour}\nlastmod: 2026-01-01\ntags: [secret]\n'
		'just':   'date: ${an_hour_ago}\nlastmod: ${in_an_hour}\ndraft:\n'
	})
	cfg := config.Config{
		root:       root
		theme:      't'
		base_url:   'https://example.com/'
		taxonomies: {
			'tag': 'tags'
		}
	}
	for c, want in {
		'':       ['just', 'later', 'out']
		'hold':   ['just', 'out']
		'drafts': ['_index', 'just', 'later', 'out', 'wip']
	} {
		site := content.build_site(config.Config{
			...cfg
			hold_future:    c != ''
			include_drafts: c == 'drafts'
		})!
		mut names := site.pages.filter(!it.is_home).map(it.title)
		names.sort()
		assert names == want, c
		assert site.drafts == if c == 'drafts' { 0 } else { 2 }
		assert site.scheduled == if c == 'hold' { 1 } else { 0 }
		mut r := new(cfg, site)!
		r.build()!
		for path in ['sitemap.xml', 'index.xml', 'posts/index.xml', 'llms.txt', 'llms-full.txt'] {
			text := os.read_file(os.join_path(root, 'public', path)) or { '' }
			assert text.contains('wip') == (c == 'drafts'), '${c} ${path}'
			assert text.contains('later') == (c != 'hold'), '${c} ${path}'
		}
		assert os.exists(os.join_path(root, 'public/tags/secret')) == (c != 'hold')
		assert os.exists(os.join_path(root, 'public/posts/wip')) == (c == 'drafts')
	}

	write_site(root, {
		'bad': 'draft: soon\n'
	})
	content.build_site(cfg) or {
		assert err.msg().contains('`draft` must be true or false'), err.msg()
		return
	}
	assert false, 'accepted `draft: soon`'
}

fn test_pages_that_only_look_like_duplicates() {
	root := os.join_path(os.temp_dir(), 'verne-distinct-${os.getpid()}')
	defer {
		os.rmdir_all(root) or {}
	}
	templates := os.join_path(root, 'themes/t/templates/_default')
	index := os.join_path(root, 'content/tags/_index.md')
	page := os.join_path(root, 'content/tags/cplusplus.md')
	// Nothing is generated under `/tags/` without a tag, nor without a template.
	for tags, theme_has_tags in {
		'':              true
		'tags: [C++]\n': false
	} {
		write_site(root, {
			'a': 'date: 2026-01-01\n${tags}'
		})
		if theme_has_tags {
			os.write_file(os.join_path(templates, 'terms.html'), 'terms')!
		} else {
			os.rm(os.join_path(templates, 'term.html'))!
		}
		os.mkdir_all(os.dir(index))!
		os.write_file(index, '---\ntitle: mine\n---\n')!
		os.write_file(page, '---\ntitle: mine\n---\n')!
		os.mkdir_all(os.join_path(root, 'static/posts/a'))!
		os.write_file(os.join_path(root, 'static/posts/a/index.html'), 'from static')!
		build(root, 'http://localhost/')!
		assert os.exists(os.join_path(root, 'public/tags/cplusplus/index.html'))
		assert os.read_file(os.join_path(root, 'public/posts/a/index.html'))! == 'from static'
	}

	write_site(root, {
		'a': 'date: 2026-01-01\ntags: [C++]\n'
	})
	os.mkdir_all(os.dir(page))!
	os.write_file(page, '---\ntitle: mine\n---\n')!
	build(root, 'http://localhost/') or {
		assert err.msg().contains('cplusplus.md would be replaced by the page of the tag "C++"'), err.msg()
		return
	}
	assert false, 'the page of a tag replaced cplusplus.md'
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
		'inline': 'date: 2026-01-02\ntags: [1.10, on, 2026]\ndescription: no\n'
		'hidden': 'date: 2026-01-02\nllms: false\n'
		'secret': 'date: 2026-01-02\nllms: no\n'
	})
	site := content.build_site(cfg)!
	assert site.pages.filter(it.llms_excluded).len == 2
	b := site.pages.filter(it.title == 'b')[0]
	inline := site.pages.filter(it.title == 'inline')[0]
	assert inline.tags == ['1.10', 'on', '2026']
	assert inline.description == 'no'
	assert b.rel_permalink == '/2026/b/'
	assert b.tags == ['Blog']
	assert b.params['tags'] or { yaml.Value('') } == yaml.Value([yaml.Value('blog')])
	assert site.pages.any(it.rel_permalink == '/posts/')

	titled := os.join_path(root, 'content/titled.md')
	os.write_file(titled, '---\ntitle: Yes\n---\n')!
	assert content.build_site(cfg)!.pages.any(it.title == 'Yes')
	os.write_file(titled, '---\ntitle: [WIP]\n---\n')!
	if _ := content.build_site(cfg) {
		assert false, 'accepted a list as a title'
	} else {
		assert err.msg().contains('`title` is a list'), err.msg()
	}

	for front, want in {
		'':                                       'needs a date'
		'tags:\n- go\ndate: 02/01/2026\n':        'not a valid date'
		'date: 2026-01-02\ntags:\n  - null\n':    'a tag is empty'
		'date: 2026-01-02\ntags:\n  - #foo\n':    'a tag is empty'
		'date: 2026-01-02\ntags: [go, [rust]]\n': 'not a list or a map'
		'date: 2026-01-02\ntags: [go\n':          'at line 4'
		'date: 2026-01-02\ndescription: [WIP]\n': '`description` is a list'
		'date: 2026-01-02\nlayout: {a: b}\n':     '`layout` is a list'
		'date: 2026-01-02\nogImage: [a.png]\n':   '`ogImage` is a list'
		'date: 2026-01-02\nogImage: yes\n':       '`ogImage` is `yes`, a boolean'
		'date: 2026-01-02\ntags: go\n':           '`tags` must be a list'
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

fn test_now_has_no_other_field() {
	assert now_object().name == 'now'
	assert now_object().get('year') != none
	assert now_object().get('yaer') == none
}

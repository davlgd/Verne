module config

import os

// The alias table, the permalink map and the taxonomy map are reachable
// only through a loaded config, so they get a fixture of their own. The
// values are the shape of a real site (the one this test used to read from
// disk, and skip when it was not there).
fn test_aliases_permalinks_and_taxonomies() {
	path := write_config('full-shape', '
title: "davlgd tech blog"
baseURL: "https://labs.davlgd.com/"
locale: "en-us"
theme: "terminal-garden"

frontmatter:
  date:
    - pubDatetime
    - date
  summary:
    - description

permalinks:
  posts: "/posts/:contentbasename/"

taxonomies:
  tag: "tags"
')!
	defer {
		os.rmdir_all(os.dir(path)) or {}
	}
	cfg := load_file(path)!
	assert cfg.title == 'davlgd tech blog'
	assert cfg.base_url == 'https://labs.davlgd.com/'
	assert cfg.locale == 'en-us'
	assert cfg.theme == 'terminal-garden'
	assert cfg.frontmatter_map['date'] == ['pubDatetime', 'date']
	assert cfg.frontmatter_map['summary'] == ['description']
	assert cfg.permalinks['posts'] == '/posts/:contentbasename/'
	assert cfg.taxonomies['tag'] == 'tags'
}

// Every other test here calls `load_file`; these three cover `load`, which
// is the entry point the CLI actually uses.
fn test_load_discovers_the_config_in_a_directory() {
	path := write_config('discovery', 'title: "Discovered"\ntheme: "any"\n')!
	dir := os.dir(path)
	defer {
		os.rmdir_all(dir) or {}
	}
	cfg := load(dir)!
	assert cfg.title == 'Discovered'
	assert cfg.source_path == path
	assert cfg.root == dir
}

fn test_load_accepts_the_yml_spelling() {
	dir := os.join_path(os.temp_dir(), 'verne-config-yml-spelling')
	os.rmdir_all(dir) or {}
	os.mkdir_all(dir)!
	defer {
		os.rmdir_all(dir) or {}
	}
	path := os.join_path(dir, 'verne.yml')
	os.write_file(path, 'title: "Short suffix"\ntheme: "any"\n')!
	cfg := load(dir)!
	assert cfg.title == 'Short suffix'
	assert cfg.source_path == path
}

fn test_load_reports_a_directory_without_a_config() {
	dir := os.join_path(os.temp_dir(), 'verne-config-no-file')
	os.rmdir_all(dir) or {}
	os.mkdir_all(dir)!
	defer {
		os.rmdir_all(dir) or {}
	}
	if _ := load(dir) {
		assert false, 'expected a directory with no verne.yaml to fail'
	} else {
		assert err.msg().contains('no verne.yaml found')
	}
}

fn test_summary_parsing() {
	dir := os.join_path(os.temp_dir(), 'verne-config-summary-test')
	os.mkdir_all(dir)!
	defer { os.rmdir_all(dir) or {} }
	path := os.join_path(dir, 'verne.yaml')
	os.write_file(path, '
title: "Book"
theme: "any"
summary:
  - title: "First"
    url: "/c/first/"
  - title: "Second"
    url: "/c/second/"
  - title: "No URL — should be skipped"
')!
	cfg := load_file(path)!
	assert cfg.summary.len == 2
	assert cfg.summary[0].title == 'First'
	assert cfg.summary[0].url == '/c/first/'
	assert cfg.summary[1].title == 'Second'
	assert cfg.summary[1].url == '/c/second/'
}

fn test_summary_absent_yields_empty_list() {
	dir := os.join_path(os.temp_dir(), 'verne-config-no-summary-test')
	os.mkdir_all(dir)!
	defer { os.rmdir_all(dir) or {} }
	path := os.join_path(dir, 'verne.yaml')
	os.write_file(path, 'title: "Plain"\ntheme: "any"\n')!
	cfg := load_file(path)!
	assert cfg.summary.len == 0
}

fn test_edit_url_parsing() {
	dir := os.join_path(os.temp_dir(), 'verne-config-edit-url-test')
	os.mkdir_all(dir)!
	defer { os.rmdir_all(dir) or {} }
	path := os.join_path(dir, 'verne.yaml')
	os.write_file(path, '
title: "Book"
theme: "any"
edit_url: "https://github.com/me/repo/edit/main/content/{path}"
')!
	cfg := load_file(path)!
	assert cfg.edit_url == 'https://github.com/me/repo/edit/main/content/{path}'
}

fn test_summary_with_headers_and_nested_children() {
	dir := os.join_path(os.temp_dir(), 'verne-config-nested-summary-test')
	os.mkdir_all(dir)!
	defer { os.rmdir_all(dir) or {} }
	path := os.join_path(dir, 'verne.yaml')
	os.write_file(path, '
title: "Book"
theme: "any"
summary:
  - title: "Welcome"
    url: "/welcome/"
  - header: "Part I"
  - title: "Installation"
    url: "/install/"
    children:
      - title: "macOS"
        url: "/install/macos/"
      - title: "Linux"
        url: "/install/linux/"
  - title: "Templates"
    url: "/templates/"
    children:
      - title: "Filters"
        url: "/templates/filters/"
        children:
          - title: "String"
            url: "/templates/filters/string/"
')!
	cfg := load_file(path)!
	assert cfg.summary.len == 4
	// Welcome — leaf
	assert cfg.summary[0].title == 'Welcome'
	assert cfg.summary[0].url == '/welcome/'
	assert !cfg.summary[0].is_header
	assert cfg.summary[0].children.len == 0
	// Part I — header (no URL, no children)
	assert cfg.summary[1].is_header
	assert cfg.summary[1].title == 'Part I'
	assert cfg.summary[1].url == ''
	// Installation with two children
	assert cfg.summary[2].title == 'Installation'
	assert cfg.summary[2].children.len == 2
	assert cfg.summary[2].children[0].title == 'macOS'
	assert cfg.summary[2].children[1].url == '/install/linux/'
	// Templates → Filters → String (3 levels)
	assert cfg.summary[3].title == 'Templates'
	assert cfg.summary[3].children.len == 1
	assert cfg.summary[3].children[0].title == 'Filters'
	// chapter_no auto-numbering: top-level leaves before the first header
	// are treated as front-matter (Welcome) and get no number; numbering
	// starts at the first chapter inside the first Part. Children are
	// scoped to parent.
	// Welcome (front-matter), then the header row, then the chapters.
	assert cfg.summary[0].chapter_no == ''
	assert cfg.summary[1].chapter_no == ''
	assert cfg.summary[2].chapter_no == '1'
	assert cfg.summary[2].children[0].chapter_no == '1.1'
	assert cfg.summary[2].children[1].chapter_no == '1.2'
	assert cfg.summary[3].chapter_no == '2'
	assert cfg.summary[3].children[0].chapter_no == '2.1'
	assert cfg.summary[3].children[0].children[0].chapter_no == '2.1.1'
	assert cfg.summary[3].children[0].children.len == 1
	assert cfg.summary[3].children[0].children[0].title == 'String'
	assert cfg.summary[3].children[0].children[0].url == '/templates/filters/string/'
}

fn write_config(name string, body string) !string {
	dir := os.join_path(os.temp_dir(), 'verne-config-${name}')
	os.mkdir_all(dir)!
	path := os.join_path(dir, 'verne.yaml')
	os.write_file(path, body)!
	return path
}

fn test_summary_rejects_javascript_scheme() {
	path := write_config('xss-summary', '
title: "Book"
theme: "any"
summary:
  - title: "Pwn"
    url: "javascript:alert(1)"
')!
	defer { os.rmdir_all(os.dir(path)) or {} }
	if _ := load_file(path) {
		assert false, 'expected javascript: URL to be rejected'
	} else {
		assert err.msg().contains('unsupported scheme')
	}
}

fn test_edit_url_requires_path_placeholder() {
	path := write_config('edit-url-no-placeholder', '
title: "Book"
theme: "any"
edit_url: "https://github.com/me/repo/edit/main/content/"
')!
	defer { os.rmdir_all(os.dir(path)) or {} }
	if _ := load_file(path) {
		assert false, 'expected missing {path} placeholder to be rejected'
	} else {
		assert err.msg().contains('{path}')
	}
}

fn test_edit_url_rejects_javascript_scheme() {
	path := write_config('edit-url-xss', '
title: "Book"
theme: "any"
edit_url: "javascript:alert({path})"
')!
	defer { os.rmdir_all(os.dir(path)) or {} }
	if _ := load_file(path) {
		assert false, 'expected javascript: edit_url to be rejected'
	} else {
		assert err.msg().contains('unsupported scheme')
	}
}

fn test_summary_must_be_a_list() {
	path := write_config('summary-not-a-list', '
title: "Book"
theme: "any"
summary: "this should be a list"
')!
	defer { os.rmdir_all(os.dir(path)) or {} }
	if _ := load_file(path) {
		assert false, 'expected scalar summary to be rejected'
	} else {
		assert err.msg().contains('must be a list')
	}
}

fn test_summary_rejects_excessive_nesting() {
	mut body := 'title: "Book"\ntheme: "any"\nsummary:\n'
	mut indent := '  '
	// Build (max_summary_depth + 2) nested levels: deeper than the bound.
	for i := 0; i < max_summary_depth + 2; i++ {
		body += '${indent}- title: "L${i}"\n'
		body += '${indent}  url: "/l${i}/"\n'
		body += '${indent}  children:\n'
		indent += '    '
	}
	path := write_config('summary-too-deep', body)!
	defer { os.rmdir_all(os.dir(path)) or {} }
	if _ := load_file(path) {
		assert false, 'expected deep nesting to be rejected'
	} else {
		assert err.msg().contains('nesting too deep')
	}
}

fn test_addresses_turned_off() {
	path := write_config('off', 'baseURL: false\nedit_url: no\nsummary: [{title: a, url: off, children: [{title: b, url: /b/}]}]\n')!
	defer {
		os.rmdir_all(os.dir(path)) or {}
	}
	cfg := load_file(path)!
	assert cfg.base_url == '' && cfg.edit_url == '' && cfg.summary[0].url == ''
	assert cfg.summary[0].children[0].url == '/b/'

	for text in ['baseURL: true', 'edit_url: on', 'taxonomies: {tag: yes}',
		'params: {defaultOgImage: true}', 'params: {githubUser: on}', 'params: {projectsTopic: on}',
		'params: {author: {url: on}}', 'params: {socials: {github: yes}}'] {
		os.write_file(path, text)!
		load_file(path) or {
			assert err.msg().contains('a boolean: write a text'), err.msg()
			continue
		}
		assert false, 'accepted ${text}'
	}
}

fn test_a_list_or_a_text_is_not_a_map() {
	path := write_config('maps', 'title: t\n')!
	defer {
		os.rmdir_all(os.dir(path)) or {}
	}
	for text in ['frontmatter: [date]', 'llms: false', 'params: [a]', 'permalinks: /:slug/',
		'taxonomies: [tags]'] {
		os.write_file(path, text)!
		load_file(path) or {
			key := text.all_before(':')
			assert err.msg().contains('`${key}` must be a map, such as'), err.msg()
			continue
		}
		assert false, 'accepted ${text}'
	}
}

fn test_date_aliases_must_be_a_list() {
	path := write_config('aliases', 'frontmatter: {date: }\n')!
	defer {
		os.rmdir_all(os.dir(path)) or {}
	}
	assert load_file(path)!.frontmatter_map.len == 0
	for text in ['frontmatter: {date: pubDatetime}', 'frontmatter: {date: {a: b}}'] {
		os.write_file(path, text)!
		load_file(path) or {
			assert err.msg().contains('`frontmatter.date` must be a list'), err.msg()
			continue
		}
		assert false, 'accepted ${text}'
	}
}

fn test_texts_that_look_like_something_else() {
	path := write_config('texts', '
title: 2026
locale: no
baseURL: "https://a.b/"
theme: on
enableRobotsTXT: true
holdFuturePages: true
llms: {enabled: Off}
frontmatter: {date: [pubDatetime, publishDate]}
permalinks: {posts: false, notes: /n/:slug/}
taxonomies: {tag: tags}
summary: [{header: 1.10}, {title: Yes, url: /x/}]
')!
	defer {
		os.rmdir_all(os.dir(path)) or {}
	}
	cfg := load_file(path)!
	assert cfg.title == '2026' && cfg.locale == 'no' && cfg.theme == 'on'
	assert cfg.hold_future && !cfg.include_drafts
	assert cfg.enable_robots && !cfg.llms_enabled
	assert cfg.frontmatter_map['date'] == ['pubDatetime', 'publishDate']
	assert cfg.permalinks == {
		'notes': '/n/:slug/'
	}
	assert cfg.taxonomies == {
		'tag': 'tags'
	}
	assert cfg.summary.map(it.title) == ['1.10', 'Yes']

	for text, name in {
		'title: [WIP]':                       'title'
		'locale: {a: b}':                     'locale'
		'frontmatter: {date: [{a: b}]}':      'frontmatter.date'
		'theme: [x]':                         'theme'
		'summary: [{title: [x], url: /x/}]':  'title'
		'summary: [{header: {a: b}}]':        'header'
		'summary: [{title: x, url: [/x/]}]':  'url'
		'baseURL: [https://a.b/]':            'baseURL'
		'edit_url: [x]':                      'edit_url'
		'permalinks: {posts: [/p/:slug/]}':   'permalinks.posts'
		'taxonomies: {tag: [tags]}':          'taxonomies.tag'
		'params: {tagline: [x]}':             'params.tagline'
		'params: {description: [x]}':         'params.description'
		'params: {handle: [x]}':              'params.handle'
		'params: {defaultOgImage: [x]}':      'params.defaultOgImage'
		'params: {githubUser: [x]}':          'params.githubUser'
		'params: {projectsTopic: [x]}':       'params.projectsTopic'
		'params: {author: {name: {a: b}}}':   'params.author.name'
		'params: {author: {url: {a: b}}}':    'params.author.url'
		'params: {socials: {rss: [x]}}':      'params.socials.rss'
		'params: {socials: {github: [x]}}':   'params.socials.github'
		'params: {socials: {gitlab: [x]}}':   'params.socials.gitlab'
		'params: {socials: {bluesky: [x]}}':  'params.socials.bluesky'
		'params: {socials: {x: [x]}}':        'params.socials.x'
		'params: {socials: {linkedin: [x]}}': 'params.socials.linkedin'
	} {
		os.write_file(path, text)!
		load_file(path) or {
			assert err.msg().contains('`${name}` is a list or a map: put it in quotes'), err.msg()
			continue
		}
		assert false, 'accepted ${text}'
	}
}

fn test_hold_future_pages_must_be_a_boolean() {
	for value, want in {
		'true':  'true'
		'false': 'false'
		'soon':  'error'
		'"yes"': 'error'
		'':      'error'
	} {
		path := write_config('hold', 'title: t\ntheme: t\nholdFuturePages: ${value}\n')!
		mut got := 'error'
		if cfg := load_file(path) {
			got = cfg.hold_future.str()
		} else {
			assert err.msg() == 'config: `holdFuturePages` must be true or false (${path})'
		}
		os.rmdir_all(os.dir(path))!
		assert got == want, value
	}
	path := write_config('hold-default', 'title: t\ntheme: t\n')!
	defer {
		os.rmdir_all(os.dir(path)) or {}
	}
	assert !load_file(path)!.hold_future
}

fn test_warnings_about_keys_without_effect() {
	for text, want in {
		'title: t\nbaseURL: https://a.b/\nlocale: en\ntheme: t\nenableRobotsTXT: true\nholdFuturePages: true\nllms: {}\nfrontmatter: {}\npermalinks: {}\ntaxonomies: {tag: tags}\nmarkup: {}\noutputs: {}\nparams: {anything: 1}\nsecurity: {}\nsummary: []\nedit_url: "https://a.b/{path}"': ''
		'baseUrl: https://a.b/':                                                                                                                                                                                                                                                              'unknown key `baseUrl`, did you mean `baseURL`?'
		'base_url: https://a.b/':                                                                                                                                                                                                                                                             'unknown key `base_url`, did you mean `baseURL`?'
		'enableRobots: false':                                                                                                                                                                                                                                                                'unknown key `enableRobots`, did you mean `enableRobotsTXT`?'
		'parts: 1':                                                                                                                                                                                                                                                                           'unknown key `parts`, ignored (values for the theme go under `params:`)'
		'output: dist':                                                                                                                                                                                                                                                                       'unknown key `output`, ignored (values for the theme go under `params:`)'
		'taxonomies: {tag: false}':                                                                                                                                                                                                                                                           ''
		'llms: {enable: false}':                                                                                                                                                                                                                                                              'unknown key `llms.enable`, only `llms.enabled` is used'
		'frontmatter: {dates: [x]}':                                                                                                                                                                                                                                                          'unknown key `frontmatter.dates`, only `frontmatter.date` is used'
		'taxonomy: {tag: tags}':                                                                                                                                                                                                                                                              'unknown key `taxonomy`, did you mean `taxonomies`?'
		'summary: [{title: a, link: /a/}]':                                                                                                                                                                                                                                                   'unknown key `link` in `summary`, only `title`, `url`, `children` and `header` are used'
		'summary: [{title: a, url: /a/, children: [{title: b, url: /b/, childs: []}]}]':                                                                                                                                                                                                      'unknown key `childs` in `summary`, only `title`, `url`, `children` and `header` are used'
		'summary: [{header: Part, children: [{title: a, link: /a/}]}]':                                                                                                                                                                                                                       '`children` is ignored next to `header` in `summary`'
		'taxonomies:':                                                                                                                                                                                                                                                                        ''
		'permalink: {posts: /:slug/}':                                                                                                                                                                                                                                                        'unknown key `permalink`, did you mean `permalinks`?'
		'menu: 1':                                                                                                                                                                                                                                                                            'unknown key `menu`, ignored (values for the theme go under `params:`)'
		'enableEmoji: true':                                                                                                                                                                                                                                                                  'unknown key `enableEmoji`, ignored (values for the theme go under `params:`)'
		'taxonomies: {tag: tags, category: categories}':                                                                                                                                                                                                                                      'the taxonomy `category: categories` is ignored, only `tag: tags` is supported'
	} {
		path := write_config('warnings', text)!
		cfg := load_file(path)!
		os.rmdir_all(os.dir(path))!
		assert cfg.warnings == if want == '' { []string{} } else { ['verne.yaml: ${want}'] }, text
	}
}

fn test_base_url_has_a_trailing_slash_and_no_path() {
	for url, want in {
		'':                          'is not set'
		'https://a.b':               ''
		'https://a.b/':              ''
		'https://a.b//':             ''
		'HTTP://localhost:1313':     ''
		'https://a.b/project':       'has a path (`/project/`)'
		'https://a.b/project/docs/': 'has a path (`/project/docs/`)'
	} {
		path := write_config('base-url', 'title: t\nbaseURL: "${url}"\n')!
		cfg := load_file(path)!
		os.rmdir_all(os.dir(path))!
		assert cfg.base_url == if url == '' { '' } else { url.trim_right('/') + '/' }
		got := cfg.base_url_warning() or { '' }
		assert if want == '' { got == '' } else { got.contains(want) }, '${url}: ${got}'
	}
	for url in ['https://a.b?x=1', 'https://a.b/#top'] {
		clean_base_url(url) or {
			assert err.msg().contains('invalid character'), err.msg()
			continue
		}
		assert false, 'accepted ${url}'
	}
}

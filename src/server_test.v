module main

import net.http
import os
import config
import highlight

fn test_inject_livereload_goes_before_the_body_close() {
	out := inject_livereload('<html><body><p>hi</p></body></html>')
	assert out.contains('data-verne-livereload')
	assert out.index('data-verne-livereload')? < out.index('</body>')?
	assert out.ends_with('</body></html>')
}

fn test_inject_livereload_matches_an_uppercase_tag() {
	out := inject_livereload('<HTML><BODY>hi</BODY></HTML>')
	assert out.contains('data-verne-livereload')
	assert out.ends_with('</BODY></HTML>')
}

fn test_inject_livereload_appends_when_there_is_no_body() {
	out := inject_livereload('just text')
	assert out.starts_with('just text')
	assert out.contains('data-verne-livereload')
}

fn watch_tree() string {
	dir := os.join_path(os.temp_dir(), 'verne-watch-${os.getpid()}')
	os.rmdir_all(dir) or {}
	os.mkdir_all(os.join_path(dir, 'content')) or { panic(err) }
	os.write_file(os.join_path(dir, 'content', 'a.md'), 'a') or { panic(err) }
	return dir
}

fn test_tree_fingerprint_tracks_the_watched_files() {
	dir := watch_tree()
	defer {
		os.rmdir_all(dir) or {}
	}
	roots := [os.join_path(dir, 'content')]
	base := tree_fingerprint(roots, '')
	assert base != 0
	assert tree_fingerprint(roots, '') == base, 'an untouched tree must fingerprint the same'

	os.write_file(os.join_path(dir, 'content', 'a.md'), 'a much longer body') or { panic(err) }
	edited := tree_fingerprint(roots, '')
	assert edited != base, 'an edit must change the fingerprint'

	os.write_file(os.join_path(dir, 'content', 'b.md'), 'b') or { panic(err) }
	added := tree_fingerprint(roots, '')
	assert added != edited, 'a new file must change the fingerprint'

	os.mv(os.join_path(dir, 'content', 'b.md'), os.join_path(dir, 'content', 'c.md')) or {
		panic(err)
	}
	renamed := tree_fingerprint(roots, '')
	assert renamed != added, 'a rename must change the fingerprint even at equal size and mtime'

	os.rm(os.join_path(dir, 'content', 'c.md')) or { panic(err) }
	assert tree_fingerprint(roots, '') == edited, 'removing the new file must restore the fingerprint'
}

fn test_tree_fingerprint_skips_hidden_files_and_the_output_dir() {
	dir := watch_tree()
	defer {
		os.rmdir_all(dir) or {}
	}
	roots := [os.join_path(dir, 'content')]
	base := tree_fingerprint(roots, '')

	os.write_file(os.join_path(dir, 'content', '.DS_Store'), 'noise') or { panic(err) }
	assert tree_fingerprint(roots, '') == base, 'hidden files must not trigger a rebuild'

	// An output directory nested under a watched root would otherwise make
	// every build look like a source change.
	public := os.join_path(dir, 'content', 'public')
	os.mkdir_all(public) or { panic(err) }
	os.write_file(os.join_path(public, 'index.html'), '<html></html>') or { panic(err) }
	assert tree_fingerprint(roots, public) == base, 'the output directory must be skipped'
	assert tree_fingerprint(roots, '') != base, 'and counted when it is not'
}

fn test_tree_fingerprint_ignores_a_missing_root() {
	assert tree_fingerprint([os.join_path(os.temp_dir(), 'verne-does-not-exist')], '') == 0
}

fn test_build_args_repeat_the_server_command_line() {
	assert build_args(ServerOptions{}, '/out') == ['build', '-o', '/out']
	assert build_args(ServerOptions{ dir: 'site', base_url: 'http://x/' }, '/out') == [
		'build',
		'-o',
		'/out',
		'-r',
		'site',
		'-u',
		'http://x/',
	]
	assert build_args(ServerOptions{ dir: 'site', drafts: true }, '/out') == [
		'build',
		'-o',
		'/out',
		'-r',
		'site',
		'--drafts',
	]
	assert build_args(ServerOptions{ config_file: 'a.yaml', output_dir: 'dist' }, '/out') == [
		'build',
		'-o',
		'/out',
		'-c',
		'a.yaml',
	]
}

fn test_unknown_address_gets_the_404_page_of_the_site() {
	root := os.join_path(os.temp_dir(), 'verne-404-${os.getpid()}')
	defer {
		os.rmdir_all(root) or {}
	}
	os.mkdir_all(os.join_path(root, 'empty'))!
	os.write_file(os.join_path(root, 'index.html'), '<body>home</body>')!
	for live in [&LiveReload(unsafe { nil }), &LiveReload{}] {
		watching := live != unsafe { nil }
		handler := FileHandler{
			root: root
			live: live
		}
		get := fn [handler] (url string) http.Response {
			return handler.handle(http.Request{ url: url })
		}
		for url in ['/nope', '/nope/?q=1', '/empty/', '/nope.css'] {
			os.rm(os.join_path(root, '404.html')) or {}
			plain := get(url)
			assert plain.status_code == 404 && plain.body == '404 not found', url
			os.mkdir(os.join_path(root, '404.html'))!
			assert get(url).body == '404 not found', url
			os.rmdir(os.join_path(root, '404.html'))!

			os.write_file(os.join_path(root, '404.html'), '<body>lost</body>')!
			page := get(url)
			assert page.status_code == 404, url
			assert page.body.starts_with('<body>lost'), url
			assert page.body.contains('data-verne-livereload') == watching, url
			assert page.header.get(.content_type)? == 'text/html; charset=utf-8', url
		}
		home := get('/')
		assert home.status_code == 200 && home.body.starts_with('<body>home')
	}
}

fn test_options_reach_the_build() {
	highlight.ensure_available() or {
		eprintln('skipped: ${err}')
		return
	}
	root := os.join_path(os.temp_dir(), 'verne-cli-drafts-${os.getpid()}')
	defer {
		os.rmdir_all(root) or {}
	}
	templates := os.join_path(root, 'themes', 't', 'templates', '_default')
	os.mkdir_all(templates)!
	os.mkdir_all(os.join_path(root, 'content'))!
	os.write_file(os.join_path(root, 'verne.yaml'), 'title: T\ntheme: t\n')!
	for file in ['css/fonts.css', 'css/style.css', 'js/app.js'] {
		asset := os.join_path(root, 'themes', 't', 'assets', file)
		os.mkdir_all(os.dir(asset))!
		os.write_file(asset, '')!
	}
	for name in ['single', 'list'] {
		os.write_file(os.join_path(templates, '${name}.html'), '{{ page.title }}')!
	}
	os.write_file(os.join_path(root, 'content', 'wip.md'), '---\ntitle: Wip\ndraft: true\n---\n')!
	page := os.join_path(root, 'public', 'wip', 'index.html')
	cmd_build([root])!
	assert !os.exists(page)
	assert build_once(resolve_server_cfg(ServerOptions{ dir: root })!)!.ends_with('/\nLeft out 1 marked `draft: true` (--drafts includes them)')
	for flag in ['-D', '--drafts'] {
		opts := parse_server_args([root, flag])!
		assert opts == ServerOptions{
			dir:    root
			drafts: true
		}
		assert build_once(resolve_server_cfg(opts)!)!.ends_with('/')
		assert os.exists(page), flag
		os.rm(page)!
		cmd_build([root, flag])!
		assert os.exists(page), flag
		os.rm(page)!
	}
	assert resolve_server_cfg(ServerOptions{ dir: root, drafts: true })!.include_drafts
	assert !resolve_server_cfg(ServerOptions{ dir: root })!.include_drafts
	for url in ['https://a.b', 'https://a.b/'] {
		assert resolve_server_cfg(ServerOptions{ dir: root, base_url: url })!.base_url == 'https://a.b/'
		cmd_build([root, '-u', url])!
		assert os.read_file(os.join_path(root, 'public', 'robots.txt'))!.contains('https://a.b/sitemap.xml')
	}
	assert left_out_note(0, 0) == none
	assert left_out_note(0, 3)? == 'Left out 3 dated in the future (--drafts includes them)'
}

fn test_parse_server_args() {
	for line, want in {
		'':               ServerOptions{}
		'site':           ServerOptions{ dir: 'site' }
		'-r site':        ServerOptions{ dir: 'site' }
		'--root site':    ServerOptions{ dir: 'site' }
		'-c a.yaml':      ServerOptions{ config_file: 'a.yaml' }
		'--config a':     ServerOptions{ config_file: 'a' }
		'-u http://x/':   ServerOptions{ base_url: 'http://x/' }
		'--base-url x':   ServerOptions{ base_url: 'x' }
		'-o out':         ServerOptions{ output_dir: 'out' }
		'--output-dir x': ServerOptions{ output_dir: 'x' }
		'-p 80':          ServerOptions{ port: 80 }
		'--port 81':      ServerOptions{ port: 81 }
		'--open':         ServerOptions{ open_browser: true }
		'--no-watch':     ServerOptions{ no_watch: true }
		'-D':             ServerOptions{ drafts: true }
		'--drafts site':  ServerOptions{ dir: 'site', drafts: true }
	} {
		assert parse_server_args(line.fields())! == want, line
	}
	for line, want in {
		'-c':          'server: -c requires a value'
		'-r':          'server: -r requires a value'
		'-u':          'server: -u requires a value'
		'-o':          'server: -o requires a value'
		'--port':      'server: --port requires a value'
		'-p 0':        'server: -p expects a port number 1..65535, got `0`'
		'--nope':      'server: unknown flag `--nope`'
		'a b':         'server: unexpected argument `b`'
		'a -r b':      'server: -r conflicts with positional DIR'
		'-c a.yaml b': 'server: -c/--config and DIR/-r are mutually exclusive'
	} {
		if got := parse_server_args(line.fields()) {
			assert false, '${line} gives ${got}'
		} else {
			assert err.msg().starts_with(want), err.msg()
		}
	}
}

@[heap]
struct Heard {
mut:
	lines []string
}

fn test_the_warnings_of_the_config_come_before_the_build() {
	root := os.join_path(os.temp_dir(), 'verne-warnings-${os.getpid()}')
	os.mkdir_all(os.join_path(root, 'content', 'posts'))!
	defer {
		os.rmdir_all(root) or {}
	}
	os.write_file(os.join_path(root, 'verne.yaml'), 'baseURL: https://a.b/c/\nfrontmater: {date: [pubDatetime]}\npermalinks: {posts: /:year/:slug/}\n')!
	os.write_file(os.join_path(root, 'content', 'posts', 'a.md'), '---\npubDatetime: 2026-01-01\n---\n')!
	mut heard := &Heard{}
	warn := fn [mut heard] (warning string) {
		heard.lines << warning
	}
	mut failure := ''
	load_site(load_cfg(root, '')!, warn) or { failure = err.msg() }
	assert failure.contains('needs a date'), failure
	assert heard.lines.len == 2, heard.lines.str()
	assert heard.lines[0].contains('did you mean `frontmatter`?')
	assert heard.lines[1].contains('has a path')
}

// fake_verne writes a stand-in for the verne binary: `rebuild` calls it as
// `<exe> build -o <staging> …`, so $3 is the staging directory.
fn fake_verne(root string, body string) string {
	exe := os.join_path(root, 'fake-verne')
	os.write_file(exe, '#!/bin/sh\n${body}\n') or { panic(err) }
	os.chmod(exe, 0o755) or { panic(err) }
	return exe
}

fn test_the_warnings_of_a_build_are_told_from_its_error() {
	warnings, reason := split_output('verne: warning: old list\nBuilt 3 pages in 2ms\n')
	assert warnings == ['verne: warning: old list']
	assert reason == 'Built 3 pages in 2ms'
	both, failure := split_output(warning_line('a\n  because') + '\nverne: template: boom\n  line 2\nverne: warning: b\n')
	assert both == ['verne: warning: a because', 'verne: warning: b']
	assert failure == 'template: boom\n  line 2'
}

fn test_rebuild_swaps_in_a_good_build_and_keeps_the_last_one_on_failure() {
	$if windows {
		return
	}
	root := watch_tree()
	defer {
		os.rmdir_all(root) or {}
	}
	page := os.join_path(root, 'public', 'index.html')
	os.mkdir_all(os.dir(page))!
	os.write_file(page, 'old')!
	cfg := config.Config{
		root:       root
		output_dir: os.dir(page)
	}

	// The build only succeeds when the server's own options reach it.
	good := fake_verne(root, '[ "$4 $5" = "-r site" ] && mkdir -p "$3" && printf new > "$3/index.html"')
	assert rebuild(good, ServerOptions{ dir: 'site' }, cfg)! == ''
	assert os.read_file(page)! == 'new'

	note := left_out_note(2, 1) or { '' }
	assert note == 'Left out 2 marked `draft: true` and 1 dated in the future (--drafts includes them)'
	noted := fake_verne(root, 'mkdir -p "$3" && printf new > "$3/index.html"; echo "Built 3 pages"; echo \'${note}\'')
	assert rebuild(noted, ServerOptions{}, cfg)! == note

	bad := fake_verne(root, 'echo "verne: template: boom" >&2; exit 1')
	mut failure := ''
	rebuild(bad, ServerOptions{}, cfg) or { failure = err.msg() }
	assert failure == 'template: boom'
	assert os.read_file(page)! == 'new'

	warned := fake_verne(root, 'echo "verne: warning: old list" >&2; echo "verne: template: boom" >&2; exit 1')
	failure = ''
	rebuild(warned, ServerOptions{}, cfg) or { failure = err.msg() }
	assert failure == 'template: boom'
	assert os.read_file(page)! == 'new'

	silent := fake_verne(root, 'exit 3')
	rebuild(silent, ServerOptions{}, cfg) or { failure = err.msg() }
	assert failure == 'the build exited with code 3'
	assert os.read_file(page)! == 'new'

	// A build killed halfway leaves a partial staging directory behind.
	killed := fake_verne(root, 'mkdir -p "$3" && printf half > "$3/index.html"; kill -9 $$')
	failure = ''
	rebuild(killed, ServerOptions{}, cfg) or { failure = err.msg() }
	assert failure != ''
	assert os.read_file(page)! == 'new'

	rebuild(os.join_path(root, 'gone'), ServerOptions{}, cfg) or { failure = err.msg() }
	assert failure.contains('restart the server')
	assert os.read_file(page)! == 'new'
}

module main

import os
import config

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
	assert build_args(ServerOptions{ config_file: 'a.yaml', output_dir: 'dist' }, '/out') == [
		'build',
		'-o',
		'/out',
		'-c',
		'a.yaml',
	]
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
	rebuild(good, ServerOptions{ dir: 'site' }, cfg)!
	assert os.read_file(page)! == 'new'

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

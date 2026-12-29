module highlight

import os
import time

const work_dir = os.join_path(os.temp_dir(), 'verne-batch-${os.getpid()}')

fn testsuite_end() {
	os.rmdir_all(work_dir) or {}
}

fn test_batch_gives_the_same_html_as_one_run_per_block() {
	cases := [
		Block{'echo "a <b> & c"', 'bash'},
		Block{'fn main() {}\n', 'v'},
		Block{'', 'bash'},
		Block{'# <pre class="chroma"> stays text\n\n', 'bash'},
		Block{'x = "é…"', 'python'},
		Block{'who knows <this>', 'nosuchlang'},
		Block{'rm', 'a; rm'},
	]
	mut batch := Batch{}
	mut html := '<h1>t</h1>'
	mut want := '<h1>t</h1>'
	for c in cases {
		html += batch.add(c.code, c.lang) + '<p>next</p>'
		want += run(c.code, c.lang, Options{})! + '<p>next</p>'
	}
	assert fill(html, batch.run(Options{}, work_dir)) == want
}

fn test_fill_leaves_other_text_alone() {
	assert fill('<p>no code</p>', []) == '<p>no code</p>'
	assert fill('', []) == ''
	assert fill('a${mark_open}0', ['X']) == 'a${mark_open}0'
	assert fill('a${mark_open}7${mark_close}b', ['X']) == 'ab'
}

fn test_split_blocks_rejects_an_unexpected_count() {
	assert split_blocks('${chroma_pre}a</pre>${chroma_pre}b</pre>', 2)! == [
		'${chroma_pre}a</pre>',
		'${chroma_pre}b</pre>',
	]
	for out in ['', 'warning\n${chroma_pre}a</pre>', '${chroma_pre}a</pre>${chroma_pre}b</pre>'] {
		split_blocks(out, 1) or { continue }
		assert false, 'accepted ${out}'
	}
}

fn test_run_files_highlights_a_group_without_falling_back() {
	if !available() {
		eprintln('skipped: chroma not found')
		return
	}
	codes := ['echo 1', '', 'echo "<b>"\n']
	mut batch := Batch{}
	for code in codes {
		batch.add(code, 'bash')
	}
	parts := batch.run_files([0, 1, 2], 'bash', Options{}, work_dir)!
	assert parts.len == codes.len
	for i, code in codes {
		assert decorate(parts[i], 'bash') == run(code, 'bash', Options{})!
	}
	assert os.ls(work_dir)! == [], 'the files must be removed'
}

fn test_batch_keeps_the_order_past_one_process() {
	mut batch := Batch{}
	for i in 0 .. max_files_per_run + 2 {
		batch.add('block${i}x', 'bash')
	}
	html := batch.run(Options{}, work_dir)
	assert html.len == max_files_per_run + 2
	for i, block in html {
		assert block.contains('block${i}x'), 'block ${i}: ${block}'
	}
}

fn test_batch_retries_one_by_one_when_a_grouped_run_fails() {
	$if windows {
		return
	}
	bin := os.join_path(os.temp_dir(), 'verne-stub-${os.getpid()}')
	os.mkdir_all(bin)!
	defer {
		os.rmdir_all(bin) or {}
	}
	// Refuses file arguments, wraps stdin in chroma's markup.
	stub := os.join_path(bin, 'chroma')
	os.write_file(stub, '#!/bin/sh\nfor a; do case "$a" in --*) ;; *) exit 1 ;; esac; done\nprintf \'<pre class="chroma"><code>\'; cat; printf \'</code></pre>\'\n')!
	os.chmod(stub, 0o755)!
	previous := os.getenv_opt('VERNE_CHROMA_PATH')
	os.setenv('VERNE_CHROMA_PATH', bin, true)
	defer {
		if p := previous {
			os.setenv('VERNE_CHROMA_PATH', p, true)
		} else {
			os.unsetenv('VERNE_CHROMA_PATH')
		}
	}
	mut batch := Batch{}
	batch.add('one', 'bash')
	batch.add('two', 'bash')
	html := batch.run(Options{}, work_dir)
	assert html.map(it.contains('class="chroma"')) == [true, true]
	assert html[0].contains('one') && html[1].contains('two')
}

fn test_batch_removes_only_old_leftovers() {
	old := os.join_path(work_dir, 'old')
	recent := os.join_path(work_dir, 'recent')
	os.mkdir_all(old)!
	os.mkdir_all(recent)!
	os.write_file(os.join_path(old, '0'), 'code')!
	before := int(time.now().unix()) - leftover_age_s - 60
	os.utime(old, before, before)!
	Batch{}.run(Options{}, work_dir)
	assert !os.exists(old)
	assert os.exists(recent)
	os.rmdir_all(recent)!
}

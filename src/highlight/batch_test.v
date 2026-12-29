module highlight

import arrays
import os
import runtime
import time

const site_root = os.join_path(os.temp_dir(), 'verne-batch-${os.getpid()}')
const test_work_dir = os.join_path(site_root, work_path)

fn testsuite_end() {
	os.rmdir_all(site_root) or {}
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
	// Output with inline styles cannot be split, so it goes block by block.
	for opts in [Options{}, Options{ no_classes: true }, Options{ line_nos: true }] {
		mut batch := Batch{}
		mut html := '<h1>t</h1>'
		mut want := '<h1>t</h1>'
		for c in cases {
			html += batch.add(c.code, c.lang) + '<p>next</p>'
			want += run(c.code, c.lang, opts)! + '<p>next</p>'
		}
		assert fill(html, batch.run(opts, site_root)) == want
	}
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
	batch.add('a = 1', 'python')
	jobs := [Job{'bash', [0]}, Job{'bash', [1, 2]}, Job{'python', [3]}]
	results := batch.run_jobs(jobs, Options{}, test_work_dir)
	assert results.map(it.len) == [1, 2, 1]
	assert decorate(results[2][0], 'python') == run('a = 1', 'python', Options{})!
	parts := arrays.flatten(results)
	for i, code in codes {
		assert decorate(parts[i], 'bash') == run(code, 'bash', Options{})!
	}
	assert os.ls(test_work_dir)! == [], 'the files must be removed'
}

fn test_cut_forgets_the_last_blocks() {
	mut batch := Batch{}
	kept := batch.add('kept', 'nosuchlang')
	assert batch.len() == 1
	batch.add('gone', 'nosuchlang')
	batch.cut(1)
	html := kept + batch.add('next', 'nosuchlang')
	got := fill(html, batch.run(Options{}, site_root))
	assert batch.len() == 2 && got.contains('kept') && got.contains('next') && !got.contains('gone')
}

fn test_batch_keeps_the_order_past_one_process() {
	mut batch := Batch{}
	for i in 0 .. max_files_per_run + 2 {
		batch.add('block${i}x', 'bash')
	}
	html := batch.run(Options{}, site_root)
	assert html.len == max_files_per_run + 2
	for i, block in html {
		assert block.contains('block${i}x'), 'block ${i}: ${block}'
	}
}

// use_stub replaces chroma with a shell script until the returned function runs.
fn use_stub(script string) !fn () {
	bin := os.join_path(os.temp_dir(), 'verne-stub-${os.getpid()}')
	os.mkdir_all(bin)!
	stub := os.join_path(bin, 'chroma')
	os.write_file(stub, '#!/bin/sh\n${script}\n')!
	os.chmod(stub, 0o755)!
	previous := os.getenv('VERNE_CHROMA_PATH')
	os.setenv('VERNE_CHROMA_PATH', bin, true)
	return fn [bin, previous] () {
		if previous == '' {
			os.unsetenv('VERNE_CHROMA_PATH')
		} else {
			os.setenv('VERNE_CHROMA_PATH', previous, true)
		}
		os.rmdir_all(bin) or {}
	}
}

fn test_a_failed_job_leaves_the_others_alone() {
	$if windows {
		return
	}
	restore := use_stub('case "$*" in *--lexer=bad*) exit 1 ;; esac\nfor a; do case "$a" in --*) ;; *) printf \'<pre class="chroma"><code>\'; cat "$a"; printf \'</code></pre>\' ;; esac; done')!
	defer {
		restore()
	}
	mut batch := Batch{}
	mut jobs := []Job{}
	for i in 0 .. 60 {
		lang := if i % 3 == 0 { 'bad' } else { 'good' }
		batch.add('block${i}', lang)
		jobs << Job{lang, [i]}
	}
	for i, parts in batch.run_jobs(jobs, Options{}, test_work_dir) {
		if i % 3 == 0 {
			assert parts == []
		} else {
			assert parts == ['${chroma_pre}<code>block${i}</code></pre>']
		}
	}
}

fn test_jobs_run_at_the_same_time() {
	$if windows {
		return
	}
	if runtime.nr_jobs() < 2 {
		return
	}
	// Each process waits for the other one, and fails after five seconds alone.
	restore := use_stub('dir=$(dirname "$0"); : > "$dir/run-$$"\nfor _ in $(seq 100); do\n[ $(ls "$dir" | grep -c run-) -gt 1 ] && printf \'<pre class="chroma"></pre>\' && exit\nsleep 0.05\ndone\nexit 1')!
	defer {
		restore()
	}
	mut batch := Batch{}
	batch.add('a', 'x')
	batch.add('b', 'y')
	results := batch.run_jobs([Job{'x', [0]}, Job{'y', [1]}], Options{}, test_work_dir)
	assert results.map(it.len) == [1, 1]
}

fn test_no_more_processes_than_the_limit() {
	$if windows {
		return
	}
	// Each process tells how many run with it.
	restore := use_stub('dir=$(dirname "$0"); : > "$dir/run-$$"; sleep 0.1\nn=$(ls "$dir" | grep -c run-); rm "$dir/run-$$"\nprintf \'<pre class="chroma">%s</pre>\' "$n"')!
	previous := os.getenv('VJOBS')
	os.setenv('VJOBS', '30', true)
	defer {
		restore()
		if previous == '' {
			os.unsetenv('VJOBS')
		} else {
			os.setenv('VJOBS', previous, true)
		}
	}
	mut batch := Batch{}
	mut jobs := []Job{}
	for i in 0 .. 30 {
		batch.add('a', 'x')
		jobs << Job{'x', [i]}
	}
	for parts in batch.run_jobs(jobs, Options{}, test_work_dir) {
		count := parts[0].find_between('">', '<').int()
		assert count >= 1 && count <= max_processes
	}
}

fn test_batch_retries_one_by_one_when_a_grouped_run_fails() {
	$if windows {
		return
	}
	// Refuses file arguments, wraps stdin in chroma's markup.
	restore := use_stub('for a; do case "$a" in --*) ;; *) exit 1 ;; esac; done\nprintf \'<pre class="chroma"><code>\'; cat; printf \'</code></pre>\'')!
	defer {
		restore()
	}
	mut batch := Batch{}
	batch.add('one', 'bash')
	batch.add('two', 'bash')
	html := batch.run(Options{}, site_root)
	assert html.map(it.contains('class="chroma"')) == [true, true]
	assert html[0].contains('one') && html[1].contains('two')
	assert os.ls(test_work_dir)! == [], 'a failed run must remove its files'
}

// aged_dir creates a directory holding one file, old enough to be a leftover.
fn aged_dir(path string) ! {
	os.mkdir_all(path)!
	os.write_file(os.join_path(path, '0'), 'code')!
	before := int(time.now().unix()) - leftover_age_s - 60
	os.utime(path, before, before)!
}

fn test_batch_removes_only_old_leftovers() {
	old := os.join_path(test_work_dir, '12-345')
	foreign := os.join_path(test_work_dir, 'my-notes')
	recent := os.join_path(test_work_dir, '12-346')
	aged_dir(old)!
	aged_dir(foreign)!
	os.mkdir_all(recent)!
	// Verne never creates subdirectories: what they hold is not its own.
	nested := os.join_path(test_work_dir, '12-347')
	os.mkdir_all(os.join_path(nested, 'sub'))!
	os.write_file(os.join_path(nested, 'sub', 'kept'), 'text')!
	aged_dir(nested)!
	Batch{}.run(Options{}, site_root)
	assert !os.exists(old)
	assert os.exists(os.join_path(foreign, '0'))
	assert os.exists(recent)
	assert os.exists(os.join_path(nested, 'sub', 'kept'))
	os.rmdir_all(foreign)!
	os.rmdir_all(recent)!
	os.rmdir_all(nested)!
}

fn test_batch_never_cleans_through_a_link() {
	$if windows {
		return
	}
	base := os.join_path(os.temp_dir(), 'verne-links-${os.getpid()}')
	defer {
		os.rmdir_all(base) or {}
	}
	outside := os.join_path(base, 'outside')
	kept := os.join_path(outside, '12-345', '0')
	// The cache, the work directory, then an entry of it links outside.
	for i, link in ['.cache', work_path, os.join_path(work_path, '12-345')] {
		aged_dir(os.dir(kept))!
		os.mkdir_all(os.join_path(outside, 'highlight'))!
		aged_dir(os.join_path(outside, 'highlight', '12-345'))!
		root := os.join_path(base, 'site${i}')
		path := os.join_path(root, link)
		os.mkdir_all(os.dir(path))!
		os.symlink(if i == 2 { os.dir(kept) } else { outside }, path)!
		Batch{}.run(Options{}, root)
		assert os.exists(kept), link
		assert os.exists(os.join_path(outside, 'highlight', '12-345', '0')), link
	}
}

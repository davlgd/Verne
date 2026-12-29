module highlight

import os
import time

fn test_fallback_when_no_chroma() {
	out := fallback('echo hi', 'bash')
	assert out == '<pre><code class="language-bash">echo hi</code></pre>'
}

fn test_fallback_no_lang() {
	out := fallback('plain text', '')
	assert out == '<pre><code>plain text</code></pre>'
}

fn test_valid_lang_filter() {
	assert valid_lang('bash')
	assert valid_lang('c++')
	assert !valid_lang('')
	assert !valid_lang('a; rm -rf /')
	assert !valid_lang('with space')
}

fn test_html_escape_in_fallback() {
	out := fallback('<script>', 'html')
	assert out.contains('&lt;script&gt;')
}

fn test_verify_matches_available() {
	r := verify()
	assert r.found == available()
	if r.found {
		assert r.path != ''
		assert r.runnable
		assert r.version != ''
	}
}

fn test_ensure_available_when_present() {
	if !available() {
		return
	}
	ensure_available() or { assert false, 'ensure_available failed: ${err}' }
}

fn test_exec_argv_feeds_stdin_and_returns_the_output() {
	$if windows {
		return
	}
	res := exec_argv('/bin/cat', [], 'hi')
	assert res.stdout == 'hi' && res.code == 0
}

fn test_exec_argv_with_a_process_that_does_not_cooperate() {
	$if windows {
		return
	}
	noisy := exec_argv('/bin/sh', ['-c', 'head -c 300000 /dev/zero | tr "\\0" e >&2; echo ok'],
		'')
	assert noisy.stdout == 'ok\n' && noisy.stderr.len == 300_000
	deaf := exec_argv('/bin/sh', ['-c', 'exit 4'], 'x'.repeat(1_000_000))
	assert deaf.code == 4
}

fn test_exec_argv_from_several_threads() {
	$if windows {
		return
	}
	done := chan bool{cap: 8}
	for _ in 0 .. 8 {
		spawn fn [done] () {
			mut ok := true
			for i in 0 .. 150 {
				ok = ok && exec_argv('/bin/echo', ['${i}'], '').stdout == '${i}\n'
			}
			done <- ok
		}()
	}
	for _ in 0 .. 8 {
		select {
			ok := <-done {
				assert ok
			}
			30 * time.second {
				assert false, 'a process never ended: a thread closed the pipes of another one'
			}
		}
	}
}

fn test_first_lines() {
	assert first_lines('a\r\nb') == 'a\nb'
	assert first_lines('0'.repeat(5000)) == '0'.repeat(2000) + '…'
	assert first_lines('') == ''
}

fn test_ensure_available_tells_why_chroma_does_not_run() {
	$if windows {
		return
	}
	bin := os.join_path(os.temp_dir(), 'verne-broken-${os.getpid()}')
	os.mkdir_all(bin)!
	previous := os.getenv_opt('VERNE_CHROMA_PATH')
	os.setenv('VERNE_CHROMA_PATH', bin, true)
	defer {
		if p := previous {
			os.setenv('VERNE_CHROMA_PATH', p, true)
		} else {
			os.unsetenv('VERNE_CHROMA_PATH')
		}
		os.rmdir_all(bin) or {}
	}
	stub := os.join_path(bin, 'chroma')
	for script, want in {
		'echo "no version is set" >&2; exit 3': 'exit code 3: no version is set\n'
		'echo out; echo err >&2; exit 2':       'exit code 2: err\nout\n'
		'kill -9 $$':                           'with signal 9\n'
		'exit 137':                             'with exit code 137\n'
		'seq 1000; exit 1':                     ': 1\n2\n3\n4\n5\n6\n7\n8\n9\n10…\n'
		'exit 1':                               'with exit code 1\n'
	} {
		os.write_file(stub, '#!/bin/sh\n${script}\n')!
		os.chmod(stub, 0o755)!
		ensure_available() or {
			assert err.msg().contains(want), err.msg()
			assert err.msg().contains('/chroma --version`'), err.msg()
			continue
		}
		assert false, 'accepted ${script}'
	}
}

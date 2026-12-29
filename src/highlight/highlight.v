// Module highlight applies syntax colouring to code with the external `chroma`
// binary (https://github.com/alecthomas/chroma). `run` pipes one block through
// stdin/stdout. `Batch`, used for page content, writes the blocks to files in
// a directory of the site's cache and names those files on the command line.
// Both use an argv array — no shell is involved, so neither the binary path
// nor the language tag can be used to inject commands.
//
// Resolution order for the chroma binary:
//   1. `$VERNE_CHROMA_PATH` if set. The value is a directory; the dot `.` means
//      the directory of the running verne binary (chroma sitting next to it).
//   2. `$PATH` lookup.
//
// Defaults match what the reference theme expects: `style: github-dark`,
// `noClasses: false`, `lineNos: false`, `tabWidth: 2`.
module highlight

import os

pub const install_url = 'https://github.com/alecthomas/chroma#using-the-chroma-command'

pub struct Options {
pub:
	style      string = 'github-dark'
	no_classes bool
	line_nos   bool
	tab_width  int = 2
}

// What chroma opens every highlighted block with, unless `no_classes` is set:
// grouped output cannot be split then, and `Batch.run` goes block by block.
// Code is HTML-escaped, so it cannot occur inside a block.
const chroma_pre = '<pre class="chroma">'

pub struct VerifyResult {
pub:
	found    bool
	path     string
	runnable bool
	version  string
	err      string
}

// resolve returns the absolute path to the chroma binary, or an empty
// string when it cannot be located. Honours `$VERNE_CHROMA_PATH` (a directory
// where `.` means "next to the verne binary") before falling back to
// the regular `$PATH` lookup.
pub fn resolve() string {
	if dir := os.getenv_opt('VERNE_CHROMA_PATH') {
		if dir != '' {
			base := if dir == '.' { os.dir(os.executable()) } else { dir }
			candidate := os.join_path(base, 'chroma')
			if os.is_executable(candidate) {
				return os.real_path(candidate)
			}
			return ''
		}
	}
	return os.find_abs_path_of_executable('chroma') or { '' }
}

// available reports whether the chroma binary can be located.
pub fn available() bool {
	return resolve() != ''
}

// verify locates the chroma binary and runs `chroma --version` to confirm
// it executes. Used by the CLI as a preflight check.
pub fn verify() VerifyResult {
	path := resolve()
	if path == '' {
		return VerifyResult{}
	}
	res := exec_argv(path, ['--version'], '')
	if res.code != 0 {
		reason := first_lines([res.stderr, res.stdout].map(it.trim_space()).filter(it != '').join('\n'))
		end := if res.killed { 'signal ${res.code - 128}' } else { 'exit code ${res.code}' }
		return VerifyResult{
			found: true
			path:  path
			err:   if reason == '' {
				end
			} else {
				'${end}: ${reason}'
			}
		}
	}
	return VerifyResult{
		found:    true
		path:     path
		runnable: true
		version:  res.stdout.trim_space()
	}
}

// first_lines keeps what fits above the advice that ends an error message.
fn first_lines(text string) string {
	lines := text.split_into_lines()
	whole := lines.join('\n')
	short := lines#[..10].join('\n').limit(2000)
	return if short.len < whole.len { short + '…' } else { whole }
}

// ensure_available is the preflight contract for any command whose output
// depends on chroma. Returns a descriptive error pointing at the install docs.
pub fn ensure_available() ! {
	r := verify()
	if !r.found {
		hint := if cp := os.getenv_opt('VERNE_CHROMA_PATH') {
			' (VERNE_CHROMA_PATH=${cp} did not yield a runnable `chroma`)'
		} else {
			''
		}
		return error('chroma binary not found${hint} — install it from ${install_url} or set VERNE_CHROMA_PATH to its directory')
	}
	if !r.runnable {
		return error('chroma at ${r.path} failed to run, with ${r.err}\nCheck that `${r.path} --version` works in this directory, or install it from ${install_url}')
	}
}

// run pipes `code` through chroma for `lang`. Returns the rendered HTML
// wrapped in `<div class="highlight">…</div>` so theme CSS targets it.
// If chroma is not installed or the lexer is unknown, falls back to a
// plain `<pre><code>` block.
pub fn run(code string, lang string, opts Options) !string {
	path := resolve()
	if path == '' {
		return fallback(code, lang)
	}
	if !valid_lang(lang) {
		return fallback(code, lang)
	}
	res := exec_argv(path, chroma_args(lang, opts), code)
	return if res.code == 0 { decorate(res.stdout, lang) } else { fallback(code, lang) }
}

fn chroma_args(lang string, opts Options) []string {
	mut args := ['--html', '--html-only', '--lexer=${lang}', '--formatter=html',
		'--style=${opts.style}']
	if opts.no_classes {
		args << '--html-inline-styles'
	}
	if opts.line_nos {
		args << '--html-lines'
	}
	return args
}

// decorate turns the HTML chroma emitted for one block into the markup themes
// target.
fn decorate(chroma_html string, lang string) string {
	body := chroma_html.trim_right('\n')
	// chroma emits `<pre class="chroma">…<code>…</code></pre>`; we decorate
	// the `<pre>` with `tabindex="0"`, attach `class="language-X"
	// data-lang="X"` to the bare `<code>`, and wrap the block in
	// `<div class="highlight">` so theme CSS can target it.
	mut decorated := body.replace_once(chroma_pre, '<pre tabindex="0" class="chroma">')
	lang_attrs := ' class="language-${escape_attr(lang)}" data-lang="${escape_attr(lang)}"'
	decorated = decorated.replace_once('<code>', '<code${lang_attrs}>')
	return '<div class="highlight">' + decorated + '</div>'
}

struct ProcessResult {
	stdout string
	stderr string
	code   int // exit code, or 128 and the number of the signal
	killed bool
}

// exec_argv spawns `path` with `args` (no shell), pipes `stdin_data` to its
// stdin, and waits for its end. Using argv + os.Process means neither the
// binary path nor any flag is interpreted by /bin/sh.
fn exec_argv(path string, args []string, stdin_data string) ProcessResult {
	mut p := os.new_process(path)
	p.set_args(args)
	p.set_redirect_stdio()
	p.run()
	// Read on the side: a process that fills this pipe would wait for ever.
	errors := spawn p.stderr_slurp()
	if stdin_data != '' {
		// A process that ends without reading its input must not end verne too.
		// The handler, unlike an ignored signal, is not passed on to the process.
		os.signal_opt(.pipe, fn (_ os.Signal) {}) or {}
		p.stdin_write(stdin_data)
	}
	os.fd_close(p.stdio_fd[0])
	// p.close() closes every descriptor still set. By then another thread may
	// have been given this number again, and would lose its own descriptor.
	p.stdio_fd[0] = -1
	stdout := p.stdout_slurp()
	stderr := errors.wait()
	p.wait()
	code, killed := p.code, p.status == .aborted && p.code > 128
	p.close()
	return ProcessResult{
		stdout: stdout
		stderr: stderr
		code:   code
		killed: killed
	}
}

fn fallback(code string, lang string) string {
	cls := if lang != '' { ' class="language-${escape_attr(lang)}"' } else { '' }
	return '<pre><code${cls}>${escape_html(code)}</code></pre>'
}

fn valid_lang(lang string) bool {
	if lang == '' || lang.len > 32 {
		return false
	}
	for c in lang {
		if !((c >= `a` && c <= `z`) || (c >= `A` && c <= `Z`) || (c >= `0` && c <= `9`) || c == `_` || c == `-` || c == `+`) {
			return false
		}
	}
	return true
}

fn escape_html(s string) string {
	return s.replace('&', '&amp;').replace('<', '&lt;').replace('>', '&gt;')
}

fn escape_attr(s string) string {
	return escape_html(s).replace('"', '&quot;')
}

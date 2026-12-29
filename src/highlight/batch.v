module highlight

import os
import time

// Batch collects the code blocks of a whole site so that one chroma process
// highlights many of them. Starting chroma takes far longer than highlighting
// a block, so one process per block dominates the build time.
@[heap]
pub struct Batch {
mut:
	blocks []Block
}

struct Block {
	code string
	lang string
}

// Files handed to one chroma process, to stay clear of the OS limit on the
// length of a command line.
const max_files_per_run = 500

// A NUL does not occur in Markdown text, so page content never looks like a
// mark by accident.
const mark_open = '\x00code:'
const mark_close = '\x00'

// add queues a block and returns the mark standing for it until `fill`.
pub fn (mut b Batch) add(code string, lang string) string {
	b.blocks << Block{
		code: code
		lang: lang
	}
	return '${mark_open}${b.blocks.len - 1}${mark_close}'
}

// run highlights the queued blocks and returns their HTML in `add` order,
// identical to what the `run` function gives for each of them.
pub fn (b &Batch) run(opts Options) []string {
	mut html := []string{len: b.blocks.len}
	mut by_lang := map[string][]int{}
	for i, block in b.blocks {
		if valid_lang(block.lang) {
			by_lang[block.lang] << i
		} else {
			html[i] = fallback(block.code, block.lang)
		}
	}
	for lang, ids in by_lang {
		for start := 0; start < ids.len; start += max_files_per_run {
			end := if start + max_files_per_run < ids.len {
				start + max_files_per_run
			} else {
				ids.len
			}
			chunk := ids[start..end]
			parts := b.run_files(chunk, lang, opts) or {
				for i in chunk {
					html[i] = run(b.blocks[i].code, lang, opts) or {
						fallback(b.blocks[i].code, lang)
					}
				}
				continue
			}
			for n, i in chunk {
				html[i] = decorate(parts[n], lang)
			}
		}
	}
	return html
}

// run_files writes the blocks `ids` to files and has a single chroma process
// highlight them all. It fails unless chroma returned one block per file.
fn (b &Batch) run_files(ids []int, lang string, opts Options) ![]string {
	path := resolve()
	if path == '' {
		return error('chroma not found')
	}
	// mkdir fails on an existing path, so nobody can plant a directory or a
	// link here first in a shared temp directory.
	dir := os.join_path(os.temp_dir(), 'verne-chroma-${os.getpid()}-${time.now().unix_nano()}')
	os.mkdir(dir, mode: 0o700)!
	defer {
		os.rmdir_all(dir) or {}
	}
	mut args := chroma_args(lang, opts)
	for i in ids {
		file := os.join_path(dir, i.str())
		os.write_file(file, b.blocks[i].code)!
		args << file
	}
	out, code := exec_argv(path, args, '')!
	if code != 0 {
		return error('chroma exited with code ${code}')
	}
	return split_blocks(out, ids.len)!
}

// split_blocks cuts chroma's output for `count` files back into blocks.
fn split_blocks(out string, count int) ![]string {
	parts := out.split(chroma_pre)
	if parts.len != count + 1 || parts[0] != '' {
		return error('expected ${count} highlighted blocks')
	}
	return parts[1..].map(chroma_pre + it)
}

// fill replaces the marks `add` left in `html` with the blocks `run` returned.
pub fn fill(html string, blocks []string) string {
	parts := html.split(mark_open)
	mut out := [parts[0]]
	for part in parts[1..] {
		n, rest := part.split_once(mark_close) or {
			out << mark_open + part
			continue
		}
		out << blocks[n.int()] or { '' }
		out << rest
	}
	return out.join('')
}

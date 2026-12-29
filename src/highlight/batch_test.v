module highlight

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
	assert fill(html, batch.run(Options{})) == want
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

module mdrender

import highlight
import os

fn render_default(src string) string {
	return render(src, Options{})
}

fn test_paragraph() {
	assert render_default('Hello.') == '<p>Hello.</p>\n'
	assert render_default('First.\nSecond.') == '<p>First.\nSecond.</p>\n'
}

fn test_heading() {
	assert render_default('# Title') == '<h1 id="title">Title<a class="anchor mono" href="#title" aria-label="Permalink to Title"><span aria-hidden="true">#</span></a></h1>\n'
	assert render_default('## Sub') == '<h2 id="sub">Sub<a class="anchor mono" href="#sub" aria-label="Permalink to Sub"><span aria-hidden="true">#</span></a></h2>\n'
	assert render_default('###### Six') == '<h6 id="six">Six<a class="anchor mono" href="#six" aria-label="Permalink to Six"><span aria-hidden="true">#</span></a></h6>\n'
	// not a heading: no space after #
	assert render_default('#Nope').starts_with('<p>')
}

fn test_emphasis_strong() {
	assert render_default('a *italic* b') == '<p>a <em>italic</em> b</p>\n'
	assert render_default('a **bold** b') == '<p>a <strong>bold</strong> b</p>\n'
	assert render_default('_alone_') == '<p><em>alone</em></p>\n'
}

fn test_inline_code() {
	assert render_default('use `git push` here') == '<p>use <code>git push</code> here</p>\n'
	assert render_default('``a`b``') == '<p><code>a`b</code></p>\n'
	assert render_default('`` `a` ``') == '<p><code>`a`</code></p>\n'
	assert render_default('` a `') == '<p><code>a</code></p>\n'
	assert render_default('`  `') == '<p><code>  </code></p>\n'
	assert render_default('html: `<a>`') == '<p>html: <code>&lt;a&gt;</code></p>\n'
}

fn test_link_and_image() {
	got := render_default('See [V](https://vlang.io/).')
	assert got == '<p>See <a href="https://vlang.io/">V</a>.</p>\n', got
	img := render_default('![Alt](/img.webp)')
	assert img == '<p><figure class="article-figure reveal"><img src="/img.webp" alt="Alt" loading="lazy"><figcaption>Alt</figcaption></figure></p>\n', img
}

fn test_link_with_title() {
	got := render_default('[home](/x "Home page")')
	assert got == '<p><a href="/x" title="Home page">home</a></p>\n'
}

fn test_autolink() {
	got := render_default('see <https://example.com> ok')
	assert got == '<p>see <a href="https://example.com">https://example.com</a> ok</p>\n'
}

fn test_fenced_code_with_filename() {
	got := render_default('```bash filename="install.sh"\necho hi\n```')
	assert got.contains('data-filename="install.sh"')
	assert got.contains('<span class="code-filename">install.sh</span>')
	assert got.contains('<span class="code-lang">bash</span>')
}

fn test_fenced_code_with_bare_filename() {
	got := render_default('```bash app.sh\necho hi\n```')
	assert got.contains('data-filename="app.sh"')
	assert got.contains('<span class="code-filename">app.sh</span>')
}

fn test_fenced_code_no_filename() {
	got := render_default('```bash\necho hi\n```')
	assert !got.contains('data-filename')
	assert !got.contains('code-filename')
	assert got.contains('<span class="code-lang">bash</span>')
}

fn test_fenced_code_nested_with_longer_opener() {
	// A 4-backtick fence wraps a 3-backtick fence — the inner ``` must NOT
	// close the outer fence; only ```` (>= opener length) does.
	src := '````markdown\n```python\ndef greet():\n    pass\n```\n````\n'
	got := render_default(src)
	assert got.contains('python'), 'inner opener stripped: ${got}'
	assert got.contains('greet'), 'inner body missing: ${got}'
	// Exactly one <pre> block — the inner ``` must not have closed the outer.
	assert got.count('<pre') == 1, 'expected exactly one <pre> block: ${got}'
}

fn test_fenced_code() {
	src := '```bash\necho hi\n```\n'
	got := render_default(src)
	assert got.contains('<div class="code-wrap reveal" data-lang="bash">'), got
	assert got.contains('echo hi') || got.contains('echo'), got
	assert got.contains('<span class="code-lang">bash</span>'), got
}

fn test_unordered_list() {
	src := '- one\n- two\n- three\n'
	got := render_default(src)
	expected := '<ul>\n<li>one</li>\n<li>two</li>\n<li>three</li>\n</ul>\n'
	assert got == expected, got
}

fn test_ordered_list() {
	src := '1. one\n2. two\n'
	got := render_default(src)
	expected := '<ol>\n<li>one</li>\n<li>two</li>\n</ol>\n'
	assert got == expected, got
}

fn test_blockquote() {
	src := '> A quote.\n> with two lines.\n'
	got := render_default(src)
	assert got.starts_with('<blockquote>')
	assert got.contains('<p>A quote.\nwith two lines.</p>')
	assert got.ends_with('</blockquote>\n')
}

fn test_callout_note_default_title() {
	got := render_default('> [!NOTE]\n> Useful information.')
	assert got.starts_with('<blockquote role="note" data-callout="note" data-callout-untitled>')
	assert got.contains('<p class="callout-badge">Note</p>')
	assert !got.contains('<p class="callout-title">')
	assert got.contains('<p>Useful information.</p>')
	assert !got.contains('[!NOTE]')
	assert got.ends_with('</blockquote>\n')
}

fn test_callout_with_inline_title_has_no_untitled_flag() {
	got := render_default('> [!NOTE] My title\n> body')
	assert got.contains('<blockquote role="note" data-callout="note">')
	assert !got.contains('data-callout-untitled')
}

fn test_callout_with_inline_title() {
	got := render_default('> [!NOTE] This is a title\n> Useful information.')
	assert got.contains('<blockquote role="note" data-callout="note">')
	assert got.contains('<p class="callout-badge">Note</p>')
	assert got.contains('<p class="callout-title">This is a title</p>')
	assert got.contains('<p>Useful information.</p>')
	assert !got.contains('[!NOTE]')
}

fn test_callout_kinds() {
	kinds := {
		'TIP':       'tip'
		'IMPORTANT': 'important'
		'WARNING':   'warning'
		'CAUTION':   'caution'
	}
	for marker, kind in kinds {
		got := render_default('> [!${marker}]\n> body')
		assert got.contains('data-callout="${kind}"'), 'missing data-callout for ${marker}'
		assert !got.contains('[!${marker}]'), 'marker leaked for ${marker}'
	}
}

fn test_callout_unknown_kind_is_plain_blockquote() {
	got := render_default('> [!UNKNOWN]\n> body')
	assert !got.contains('data-callout')
	assert got.contains('[!UNKNOWN]')
}

fn test_callout_only_marker_no_body() {
	got := render_default('> [!TIP]')
	assert got.contains('<blockquote role="note" data-callout="tip" data-callout-untitled>')
	assert got.contains('<p class="callout-badge">Tip</p>')
	assert !got.contains('<p class="callout-title">')
	assert got.ends_with('</blockquote>\n')
}

fn test_callout_title_inline_formatting() {
	got := render_default('> [!WARNING] **Bold** title\n> body')
	assert got.contains('<p class="callout-title"><strong>Bold</strong> title</p>')
}

fn test_callout_marker_only_on_first_line() {
	got := render_default('> Intro line.\n> [!NOTE] not a title\n> body')
	assert !got.contains('data-callout')
	assert got.contains('[!NOTE]')
}

fn test_hr() {
	assert render_default('---') == '<hr>\n'
	assert render_default('***') == '<hr>\n'
}

fn test_html_passthrough() {
	got := render_default('<div class="x">raw</div>\n')
	assert got.starts_with('<div class="x">'), got
}

fn test_escape_in_text() {
	got := render_default('a < b & c > d')
	assert got == '<p>a &lt; b &amp; c &gt; d</p>\n'
}

fn test_plain_strips_markup() {
	src := '# Title\n\nA *fast* [link](/x) and `code`.\n\n```bash\nignored\n```\n'
	p := plain(src)
	assert p.contains('Title')
	assert p.contains('A fast link and code.')
	// Code-block contents count as words (kept in plain + word_count).
	assert p.contains('ignored')
	assert !p.contains('`')
}

fn test_word_count_and_reading_time() {
	src := '# T\n\nOne two three four five.\n'
	assert word_count(src) == 6
	assert reading_time(src) == 1
}

fn test_codeblock_with_html_inside_is_escaped() {
	src := '```html\n<div>x</div>\n```\n'
	got := render_default(src)
	// chroma renders as token spans with escaped angle brackets; either
	// way the literal `<div>` must not appear unescaped in the output.
	assert !got.contains('<div>x</div>'), got
	assert got.contains('&lt;') && got.contains('div'), got
}

fn test_paragraph_break_on_blank_line() {
	got := render_default('A.\n\nB.')
	assert got == '<p>A.</p>\n<p>B.</p>\n'
}

fn test_multiple_blocks() {
	src := '# Title\n\nIntro.\n\n## Sub\n\n- a\n- b\n'
	got := render_default(src)
	assert got.starts_with('<h1 id="title">Title')
	assert got.contains('<p>Intro.</p>')
	assert got.contains('<h2 id="sub">Sub')
	assert got.contains('<ul>')
}

fn test_batched_code_blocks_render_the_same_once_filled() {
	src := '```bash\necho 1\n```\n\n> ```v\n> fn f() {}\n> ```\n\n- item\n\n  ```python\n  x = 1\n  ```\n\n```\nplain\n```\n'
	mut batch := &highlight.Batch{}
	html := render(src, Options{ batch: batch })
	assert highlight.fill(html, batch.run(highlight.Options{}, batch_dir())) == render(src, Options{})
}

fn test_a_nul_in_the_source_cannot_forge_a_code_block() {
	mut batch := &highlight.Batch{}
	html := render('forged \x00code:0\x00 end\n\n```bash\nsecret\n```\n', Options{ batch: batch })
	out := highlight.fill(html, batch.run(highlight.Options{}, batch_dir()))
	assert out.contains('forged \uFFFDcode:0\uFFFD end')
	assert out.count('secret') == 1
	assert !out.contains('\x00')
}

fn batch_dir() string {
	return os.join_path(os.temp_dir(), 'verne-mdrender-${os.getpid()}')
}

fn testsuite_end() {
	os.rmdir_all(batch_dir()) or {}
}

struct RenderCase {
	name string
	src  string
	want string
}

fn test_lists() {
	nested := '<ul>\n<li>a\n<ul>\n<li>b</li>\n</ul>\n</li>\n<li>c</li>\n</ul>\n'
	cases := [
		RenderCase{'nested, 2 spaces', '- a\n  - b\n- c', nested},
		RenderCase{'nested, 3 spaces', '- a\n   - b\n- c', nested},
		RenderCase{'nested, 4 spaces', '- a\n    - b\n- c', nested},
		RenderCase{'nested, tab', '- a\n\t- b\n- c', nested},
		RenderCase{'bullets under a number, 2 spaces', '1. a\n  - b\n2. c', '<ol>\n<li>a\n<ul>\n<li>b</li>\n</ul>\n</li>\n<li>c</li>\n</ol>\n'},
		RenderCase{'numbers under a bullet', '- a\n  1. b\n  2. c', '<ul>\n<li>a\n<ol>\n<li>b</li>\n<li>c</li>\n</ol>\n</li>\n</ul>\n'},
		RenderCase{'back to the first level', '- a\n  - b\n    - c\n- d', '<ul>\n<li>a\n<ul>\n<li>b\n<ul>\n<li>c</li>\n</ul>\n</li>\n</ul>\n</li>\n<li>d</li>\n</ul>\n'},
		RenderCase{'start number', '3. a\n4. b', '<ol start="3">\n<li>a</li>\n<li>b</li>\n</ol>\n'},
		RenderCase{'start at zero', '0. a', '<ol start="0">\n<li>a</li>\n</ol>\n'},
		RenderCase{'second paragraph', '1. a\n\n   b\n2. c', '<ol>\n<li>\n<p>a</p>\n<p>b</p>\n</li>\n<li>\n<p>c</p>\n</li>\n</ol>\n'},
		RenderCase{'blank lines between items', '- a\n\n- b\n\n\n- c', '<ul>\n<li>a</li>\n<li>b</li>\n<li>c</li>\n</ul>\n'},
		RenderCase{'text after the list', '- a\n\nb', '<ul>\n<li>a</li>\n</ul>\n<p>b</p>\n'},
		RenderCase{'wrapped text', '- a\n  b', '<ul>\n<li>a\nb</li>\n</ul>\n'},
		RenderCase{'a year at the start of a line', '- since\n  2024. Yes', '<ul>\n<li>since\n2024. Yes</li>\n</ul>\n'},
		RenderCase{'quote', '- > a', '<ul>\n<li>\n<blockquote>\n<p>a</p>\n</blockquote>\n</li>\n</ul>\n'},
		RenderCase{'custom element', '- <form-field></form-field> *b*', '<ul>\n<li><form-field></form-field> <em>b</em></li>\n</ul>\n'},
		RenderCase{'wrapped line with a custom element', '1. a\n<form-field></form-field> b\n2. c', '<ol>\n<li>a\n<form-field></form-field> b</li>\n<li>c</li>\n</ol>\n'},
		RenderCase{'inline HTML', '- <kbd>K</kbd> *b*', '<ul>\n<li><kbd>K</kbd> <em>b</em></li>\n</ul>\n'},
		RenderCase{'empty item without trailing space', '- a\n-\n- c', '<ul>\n<li>a</li>\n<li></li>\n<li>c</li>\n</ul>\n'},
		RenderCase{'empty number without trailing space', '1. a\n2.\n3. c', '<ol>\n<li>a</li>\n<li></li>\n<li>c</li>\n</ol>\n'},
		RenderCase{'lone dash in a paragraph', 'a\n-\nb', '<p>a\n-\nb</p>\n'},
		RenderCase{'empty item', '- \n- a', '<ul>\n<li></li>\n<li>a</li>\n</ul>\n'},
		RenderCase{'rule after a list', '- a\n- - -', '<ul>\n<li>a</li>\n</ul>\n<hr>\n'},
		RenderCase{'year in prose', 'since\n2024. Yes', '<p>since\n2024. Yes</p>\n'},
		RenderCase{'unindented wrapped line', '1. a\nb\n2. c\n3. d', '<ol>\n<li>a\nb</li>\n<li>c</li>\n<li>d</li>\n</ol>\n'},
		RenderCase{'unindented wrapped line, nested', '- a\n  - b\nc', '<ul>\n<li>a\n<ul>\n<li>b\nc</li>\n</ul>\n</li>\n</ul>\n'},
		RenderCase{'wrapped line with a pipe', '1. a\n`x | y` b\n2. c', '<ol>\n<li>a\n<code>x | y</code> b</li>\n<li>c</li>\n</ol>\n'},
		RenderCase{'wrapped line with inline HTML', '1. a\n<kbd>K</kbd> b\n2. c', '<ol>\n<li>a\n<kbd>K</kbd> b</li>\n<li>c</li>\n</ol>\n'},
		RenderCase{'HTML block right after a list', '- a\n<div>b</div>', '<ul>\n<li>a</li>\n</ul>\n<div>b</div>\n'},
		RenderCase{'table right after a list', '- a\n| b |\n| --- |', '<ul>\n<li>a</li>\n</ul>\n<table>\n<thead>\n<tr><th>b</th></tr>\n</thead>\n</table>\n'},
		RenderCase{'text right after a table in an item', '- a\n\n  | b |\n  | --- |\n  | c |\nd', '<ul>\n<li>\n<p>a</p>\n<table>\n<thead>\n<tr><th>b</th></tr>\n</thead>\n<tbody>\n<tr><td>c</td></tr>\n</tbody>\n</table>\n</li>\n</ul>\n<p>d</p>\n'},
		RenderCase{'text right after HTML in an item', '- a\n\n  <div>\n  b\n  </div>\nc', '<ul>\n<li>\n<p>a</p>\n<div>\nb\n</div>\n</li>\n</ul>\n<p>c</p>\n'},
		RenderCase{'mixed indentation', '1. a\n   b\n  - c\n    - d', '<ol>\n<li>a\nb\n<ul>\n<li>c\n<ul>\n<li>d</li>\n</ul>\n</li>\n</ul>\n</li>\n</ol>\n'},
		RenderCase{'text right after a quote in a nested item', '- a\n  - b\n    > q\nc', '<ul>\n<li>a\n<ul>\n<li>b\n<blockquote>\n<p>q</p>\n</blockquote>\n</li>\n</ul>\n</li>\n</ul>\n<p>c</p>\n'},
		RenderCase{'text right after HTML in a nested item', '- a\n  - b\n\n    <div>\n    </div>\nc', '<ul>\n<li>a\n<ul>\n<li>\n<p>b</p>\n<div>\n</div>\n</li>\n</ul>\n</li>\n</ul>\n<p>c</p>\n'},
		RenderCase{'item starting with a block tag', '- <div>*a*</div>\n\n  b\n- <p>c</p>\nd', '<ul>\n<li>\n<div>*a*</div>\n<p>b</p>\n</li>\n<li>\n<p>c</p>\n</li>\n</ul>\n<p>d</p>\n'},
		RenderCase{'wrapped text after an item with HTML', '- a\n  - <div>x</div>\n  - b\nc', '<ul>\n<li>a\n<ul>\n<li>\n<div>x</div>\n</li>\n<li>b\nc</li>\n</ul>\n</li>\n</ul>\n'},
		RenderCase{'number with a parenthesis', '1) a\n2) b', '<ol>\n<li>a</li>\n<li>b</li>\n</ol>\n'},
		RenderCase{'plus as a bullet', '+ a\n+ b', '<ul>\n<li>a</li>\n<li>b</li>\n</ul>\n'},
		RenderCase{'number too long for a list', '1234567890. a', '<p>1234567890. a</p>\n'},
		RenderCase{'text that starts like a quote', '1. >= a\nb\n2. c', '<ol>\n<li>&gt;= a\nb</li>\n<li>c</li>\n</ol>\n'},
		RenderCase{'rule right after a list', '- a\n---\n', '<ul>\n<li>a</li>\n</ul>\n<hr>\n'},
		RenderCase{'other kind of list', '- a\n2. b', '<ul>\n<li>a</li>\n</ul>\n<ol start="2">\n<li>b</li>\n</ol>\n'},
		RenderCase{'three levels under a number, 2 spaces', '1. a\n  - b\n    - c', '<ol>\n<li>a\n<ul>\n<li>b\n<ul>\n<li>c</li>\n</ul>\n</li>\n</ul>\n</li>\n</ol>\n'},
		RenderCase{'paragraph of a nested item, 2 spaces', '1. a\n  - b\n\n    c', '<ol>\n<li>a\n<ul>\n<li>\n<p>b</p>\n<p>c</p>\n</li>\n</ul>\n</li>\n</ol>\n'},
		RenderCase{'three backticks in a wrapped line', 'a\n  ```b``` c\n\nd', '<p>a\n  <code>b</code> c</p>\n<p>d</p>\n'},
		RenderCase{'list right after a paragraph', 'a:\n1. b', '<p>a:</p>\n<ol>\n<li>b</li>\n</ol>\n'},
	]
	for c in cases {
		got := render_default(c.src)
		assert got == c.want, '${c.name}: ${got}'
	}
}

fn test_code_block_in_a_list_item() {
	// With and without a blank line, the numbering goes on and the code keeps
	// its own indentation, tabs included.
	for gap in ['', '\n'] {
		got := render_default('1. a\n${gap}   ```\n   all:\n   \techo\n\n     x\n   ```\n2. b')
		assert got.count('<ol') == 1, got
		assert got.count('<li>') == 2, got
		assert got.contains('<code>all:\n\techo\n\n  x\n</code>'), got
	}
}

fn test_indented_fence_loses_its_own_indentation_only() {
	got := render_default('  ```\n  a\n    b\n c\n  ```')
	assert got.contains('<code>a\n  b\nc\n</code>'), got
}

fn test_deep_nesting_is_bounded() {
	got := render_default('- * '.repeat(20_000) + 'end')
	assert got.count('<ul>') == max_depth
	assert got.count('</ul>') == max_depth
	assert got.contains('end')
	quotes := render_default('> '.repeat(20_000) + 'end')
	assert quotes.count('<blockquote>') == max_depth
	assert quotes.count('</blockquote>') == max_depth
	assert quotes.contains('end')
	mixed := render_default('- > '.repeat(1_000) + 'end')
	assert mixed.count('<ul>') + mixed.count('<blockquote>') == max_depth
}

fn test_a_paragraph_can_start_with_an_autolink() {
	want := '<p><a href="https://example.com">https://example.com</a> *</p>\n'
	assert render_default('<https://example.com> *') == want
}

fn test_code_block_indented_less_than_the_item_text() {
	for src in ['1. a\n      ```\n      b:\n        c\n      ```\n  note',
		'1. a\n   b\n\n  ```\n  b:\n    c\n  ```', '1. a\n  ```\n  b:\n    c\n  ```',
		'10. a\n   ```\n   b:\n     c\n   ```', '1. a\n   - ~~~\n     x\n  ~~~\n  b:\n    c\n  ~~~'] {
		assert render_default(src).contains('<code>b:\n  c\n</code>'), src
	}
}

fn test_text_after_an_open_fence_leaves_the_item() {
	for src in ['- ```\n  a\nb', '- a\n\t```\n\ta\nb', '- a\n  * * *\nb'] {
		got := render_default(src)
		assert got.ends_with('</ul>\n<p>b</p>\n'), got
	}
}

fn test_text_wraps_after_an_item_with_an_open_fence() {
	mut got := render_default('- a\n  - ```\n    x\n  - b\nc')
	assert got.ends_with('<li>b\nc</li>\n</ul>\n</li>\n</ul>\n'), got
	got = render_default('1. a\n  - ```sh\n    x\n    ```\n  - b\nwrapped\n2. c')
	assert got.ends_with('<li>b\nwrapped</li>\n</ul>\n</li>\n<li>c</li>\n</ol>\n'), got
	got = render_default('1. a\n    - b\n    ```sh\n    x\n    ```\n   text\nwrapped\n2. c')
	assert got.ends_with('text\nwrapped</li>\n<li>c</li>\n</ol>\n'), got
}

fn test_blocks_in_an_item_accept_a_margin() {
	quote := '<blockquote>\n<p>b</p>\n</blockquote>\n'
	for marker in ['- ', '1. '] {
		for source, want in {
			'> b\n    > c':   '<blockquote>\n<p>b\nc</p>\n</blockquote>\n'
			'> b':            quote
			'<div>*b*</div>': '    <div>*b*</div>\n'
		} {
			got := render_default('${marker}a\n\n    ${source}')
			assert got.contains('<p>a</p>\n'), got
			assert got.replace(' ', '').contains(want.replace(' ', '') + '</li>'), got
		}
		got := render_default('${marker}a\n\n    ## B c')
		assert got.contains('<h2 id="b-c">B c<a '), got
	}
	assert render_default('a\n   > b') == '<p>a</p>\n${quote}'
	// An inline tag does not start a block because it is indented.
	assert render_default('  <kbd>K</kbd> *b*').contains('<em>b</em>')
}

fn test_toc_and_plain_follow_every_code_block() {
	src := '- ```sh\n  ## comment\n  ```\n\n~~~\n```\n## code\n~~~\n\n## Real *title*\n'
	toc := table_of_contents(src)
	assert toc.count('<li>') == 1, toc
	assert toc.contains('Real'), toc
	assert plain(src).ends_with('## code Real title'), plain(src)
	assert plain('- a\n\t```sh\n\t# b\n\t```\n') == 'a # b'
	for closed in ['- ```sh\n\tmake\n\t```\n\n  ## Install', '* * *\n\n  ```sh\nmake\n  ```\n\n## Install'] {
		assert table_of_contents(closed).contains('Install'), closed
	}
	for heading in ['1. ## Setup', '- - ## Setup', '- a\n\n  ## Setup', '- a\n  1. ## Setup'] {
		assert table_of_contents(heading).contains('<a href="#setup">Setup</a>'), heading
		assert !plain(heading).contains('#'), plain(heading)
	}
	assert table_of_contents('a\n2. ## b') == ''
	assert table_of_contents('1. a\n  - ```sh\n    ## comment\n    ```\n') == ''
	assert table_of_contents('- a\n    - b\n    ```sh\n    ## comment\n    make\n    ```\n') == ''
	// Lines that look like a fence without being one.
	for text in ['1. a\n  b\n      ```\n\n## Install', '>90% a\n    ```\n\n## Install',
		'<div>\n## a\n</div>\n\n## Install', 'a\n| b |\n| --- |\n    ```\n\n## Install',
		'a\n    ```\n\n## Install', '<pre>\n```\n</pre>\n\n## Install',
		'- <pre>\n  ```\n  </pre>\n\n## Install', '- a\n      ```\n\n## Install', 'a\n2. ```\n\n## Install'] {
		assert render_default(text).contains('<h2 id="install">'), text
		assert table_of_contents(text).count('<li>') == 1, text
		assert plain(text).ends_with(' Install'), plain(text)
	}
	assert !table_of_contents('  <kbd>K</kbd>\n```\n## a\n```').contains('<li>')
	// The block ends with its item, even without a closing fence.
	for unclosed in ['- ```sh\n  make\n\n## Install\n', '1. - ```sh\n     make\n## Install\n',
		'- \n\n  ```sh\n  make\n\n## Install\n', '- \n  - \n\n  ```sh\n  make\n\n## Install\n',
		'- \n  - \n\n    ```sh\n    make\n  ## Install\n'] {
		assert table_of_contents(unclosed).contains('Install'), unclosed
		assert plain(unclosed) == 'make Install', plain(unclosed)
	}
}

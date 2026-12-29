module mdrender

import highlight
import os
import time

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

fn test_emphasis_follows_commonmark() {
	for src, want in {
		// Underscores inside words are text, stars are not.
		'snake_case_name':         'snake_case_name'
		'a*b*c':                   'a<em>b</em>c'
		'_a_b':                    '_a_b'
		'(_a_)':                   '(<em>a</em>)'
		'été_a_été':               'été_a_été'
		'«_a_»':                   '«<em>a</em>»'
		// Spaces and punctuation decide what opens and what closes.
		'2 * 3 * 4':               '2 * 3 * 4'
		'a * b*':                  'a * b*'
		'**a.**b':                 '**a.**b'
		'**a**.':                  '<strong>a</strong>.'
		'*a\u00a0*':               '*a\u00a0*'
		// Nesting.
		'***a***':                 '<em><strong>a</strong></em>'
		'***a** b*':               '<em><strong>a</strong> b</em>'
		'***a* b**':               '<strong><em>a</em> b</strong>'
		'**a *b* c**':             '<strong>a <em>b</em> c</strong>'
		'*a **b** c*':             '<em>a <strong>b</strong> c</em>'
		'****a****':               '<strong><strong>a</strong></strong>'
		'“*(a)*”':                 '“<em>(a)</em>”'
		'**a*b***c*':              '<strong>a<em>b</em></strong>c*'
		'**a*b* c*':               '*<em>a<em>b</em> c</em>'
		'a***b***c':               'a<em><strong>b</strong></em>c'
		'foo _(a)_-b':             'foo <em>(a)</em>-b'
		'foo-_(bar)_':             'foo-<em>(bar)</em>'
		'*£*bravo':                '*£*bravo'
		'*→*a *😀*a *é*a':         '*→*a *😀*a <em>é</em>a'
		'*a _b* c_':               '<em>a _b</em> c_'
		'**a*':                    '*<em>a</em>'
		'*a**b*':                  '<em>a**b</em>'
		'*a **b':                  '*a **b'
		// What a code span, a link or an escape holds does not count.
		'*a `*` b*':               '<em>a <code>*</code> b</em>'
		'*a [b*](/u)':             '*a <a href="/u">b*</a>'
		'*a \\* b*':               '<em>a * b</em>'
		'~~a~~ b':                 '<del>a</del> b'
		'~~a *b*~~':               '<del>a <em>b</em></del>'
		'~a~ ~~ b ~~ ~~~c~~~ ~~d': '~a~ ~~ b ~~ ~~~c~~~ ~~d'
		'[*a*](/u)':               '<a href="/u"><em>a</em></a>'
	} {
		assert render_default(src) == '<p>${want}</p>\n', src
	}
}

fn test_escaped_characters_are_text() {
	assert render_default('\\<script\\> \\& \\" \\a') == '<p>&lt;script&gt; &amp; &quot; \\a</p>\n'
	assert plain('\\<b\\> &eacute;&#33; <kbd>K</kbd> & R') == '<b> é! K & R'
	assert render_default('a &#; &#x;') == '<p>a &amp;#; &amp;#x;</p>\n'
}

// Without what InlineOutput, Spans and RawHtml remember, or without the limits of
// the addresses, each takes minutes.
fn test_unmatched_markers_are_read_in_linear_time() {
	mut runs := ''
	for size in 1 .. 300 {
		runs += ' ' + '`'.repeat(size)
	}
	watch := time.new_stopwatch()
	for src in ['*a '.repeat(100_000) + 'a_ '.repeat(100_000), '['.repeat(100_000) + runs,
		'\\``'.repeat(100_000), '[a]('.repeat(100_000), '[a](b (c'.repeat(100_000),
		'a ' + '<https://'.repeat(100_000), 'a ' + '<!-- '.repeat(100_000)] {
		render_default(src)
	}
	assert watch.elapsed().seconds() < 10
}

fn test_quotes_next_to_emphasis() {
	for src, want in {
		'**"Hello"** she': '<strong>&ldquo;Hello&rdquo;</strong> she'
		'~~*"a"*~~':       '<del><em>&ldquo;a&rdquo;</em></del>'
		'"*a*" b':         '&ldquo;<em>a</em>&rdquo; b'
		'["a"](/u)':       '<a href="/u">&ldquo;a&rdquo;</a>'
	} {
		assert render_default(src) == '<p>${want}</p>\n', src
	}
}

fn test_image_text_has_no_markup() {
	got := render_default('![a *b* \\[c\\] "d"](/u)')
	assert got.contains('alt="a b [c] &quot;d&quot;"'), got
	assert got.contains('<figcaption>a b [c] &quot;d&quot;</figcaption>'), got
}

fn test_unclosed_backticks_do_not_hide_a_closed_span() {
	for src, want in {
		'[a `` b](/u) `c` ``` [d](/v)': '<a href="/u">a `` b</a> <code>c</code> ``` <a href="/v">d</a>'
		'[`*`a`':                       '[<code>*</code>a`'
		'\\`a `b` [c `d]` e](/u) `f':   '`a <code>b</code> <a href="/u">c <code>d]</code> e</a> `f'
	} {
		assert render_default(src) == '<p>${want}</p>\n', src
	}
}

fn test_addresses_and_file_names_are_escaped() {
	got := render_default('<https://a.b/"&c> ![i](/x"&y "a\\"<b>") [l](/x"&y)')
	assert got.contains('<a href="https://a.b/&quot;&amp;c">https://a.b/&quot;&amp;c</a>'), got
	assert got.contains('src="/x&quot;&amp;y"') && got.contains('title="a&quot;&lt;b&gt;"'), got
	assert got.contains('<a href="/x&quot;&amp;y">'), got
	code := render_default('```js {filename="<a>&.js"}\n```')
	assert code.contains('&lt;a&gt;&amp;.js') && !code.contains('<a>'), code
}

fn test_links_nested_too_deeply_are_text() {
	got := render_default('['.repeat(5000) + 'a' + '](u)'.repeat(5000))
	assert got.count('<a href="u">') == max_depth
	assert got.contains('[a](u)')
	images := plain('!['.repeat(5000) + 'a' + '](u)'.repeat(5000))
	assert images.contains('![a](u)') && images.count('](u)') == 5000 - max_depth
	assert plain('[!['.repeat(5000) + 'a' + '](u)](u)'.repeat(5000)).count('](u)') == 10_000 - max_depth
}

fn test_plain_keeps_the_text_that_a_reader_sees() {
	for src, want in {
		'`NO_COLOR` and snake_case':                  'NO_COLOR and snake_case'
		'2 * 3, *a* and ~~b~~':                       '2 * 3, a and b'
		'*a\nb*\n\n*c':                               'a b *c'
		'- *a*\n- b*':                                'a b*'
		'![an *image*](/i.png) \\*x\\*':              'an image *x*'
		'one *two\n\n---\n\n* * *\nthree*':           'one *two three*'
		'> - a *b\n> - c*\n>\n> > d':                 'a *b c* d'
		'a *b\n> c* d':                               'a *b c* d'
		'| *A | b* |\n| --- | --- |\n| `c` | |':      '*A b* c'
		'<div>\na*b*c\n</div>':                       'a*b*c'
		'one<br>two<BR/>three<wbr>s':                 'one two threes'
		'<!-- a > b -->\n\nc':                        'c'
		'<style>\n.a > b { }\n</style><p>c':          'c'
		'<script>x</script >\nafter':                 'after'
		'<div title="a > b" id=\'>\'>t</div>':        't'
		'<div>a <!-- <b> --> b<!-- c</div>':          'a  b'
		'<style>a':                                   ''
		'<SCRIPT>if (a < b) {}</Script> c':           'c'
		'<ul><li>one</li><li>t<b>w</b>o</li></ul>':   'one  two'
		'<kbd>K</kbd> &amp; a < b &lt;c&gt;':         'K & a < b <c>'
		'Intro\n<style>.a{color:red}</style>':        'Intro'
		'Hello <script>track()</script>you':          'Hello you'
		'Hello <script>track()</script >you':         'Hello you'
		'<div>&#; &#x; a & b; &lt;</div>':            '&#; &#x; a & b; <'
		'<div title = "a > b">c</div>':               'c'
		'a <b title = "c > d">e</b>':                 'a e'
		'Press <kbd title="a > b">K</kbd>':           'Press K'
		'a <script>b':                                'a b'
		'Intro\n<ul><li>one</li><li>two</li></ul>':   'Intro one  two'
		'| <ul><li>a</li><li>b</li></ul> |\n| --- |': 'a  b'
		'x<p>y</p>z &#; &#x; &;':                     'x y z &#; &#x; &;'
		'text <!-- a > b -->c':                       'text c'
		'a <!-- b':                                   'a <!-- b'
		'<style>\n.a { }\n\n.b { }\n</style>\n\nc':   'c'
		'<!-- a\n\n## b -->\n*c*':                    'c'
		'- <!-- a\n\n  b\n  -->\n- c':                'c'
		'<pre>a\n\n*b*</pre>\n*c*':                   'a *b* c'
		'![diagram](/i.png "How it flows")':          'How it flows'
		'<div>a<':                                    'a<'
		'<div>a <b':                                  'a'
		'> [!NOTE] A *title*\n> text':                'A title text'
		'```\n*a* < b\n\n  c\n```\nd':                '*a* < b c d'
		'# *a\n## b*\nc < d & "e"':                   '*a b* c < d & "e"'
		'see [the *docs*](/d) <https://x>':           'see the docs https://x'
		'> quoted *text*\n\n## A *title*':            'quoted text A title'
		'1. one\n2. two':                             'one two'
	} {
		assert plain(src) == want, src
	}
}

fn test_link_destinations_and_titles() {
	for src, want in {
		'[V](https://x.y/V_(lang))':     '<a href="https://x.y/V_(lang)">V</a>'
		'([V](/a_(b_(c)))) d':           '(<a href="/a_(b_(c))">V</a>) d'
		'[a](/b_\\(c)':                  '<a href="/b_(c">a</a>'
		'[a](/x\\_y)':                   '<a href="/x_y">a</a>'
		'[a](</b (c>)':                  '<a href="/b (c">a</a>'
		'[a](/b(c)':                     '[a](/b(c)'
		'[a]( /b\n"t \\"u\\"" )':        '<a href="/b" title="t &quot;u&quot;">a</a>'
		"[a](/b 'it (is)')":             '<a href="/b" title="it (is)">a</a>'
		'[a](/b (t))':                   '<a href="/b" title="t">a</a>'
		'[a](/b"t")':                    '<a href="/b&quot;t&quot;">a</a>'
		'[a](/b c)':                     '[a](/b c)'
		'[a]()':                         '<a href="">a</a>'
		'[a](':                          '[a]('
		'[a](<b':                        '[a](&lt;b'
		'``a`':                          '``a`'
		'[a``b`](/c)':                   '<a href="/c">a``b`</a>'
		'[`]`](/b)':                     '<a href="/b"><code>]</code></a>'
		'[a\\]b](/c)':                   '<a href="/c">a]b</a>'
		'[a](</b>"t")':                  '[a](</b>&rdquo;t&rdquo;)'
		'[a](</b\n>)':                   '[a](&lt;/b\n&gt;)'
		'[a](</b\\>c\\)>)':              '<a href="/b&gt;c)">a</a>'
		'[a](/b\t"t")':                  '<a href="/b" title="t">a</a>'
		'[a](/b\\c)':                    '<a href="/b\\c">a</a>'
		'[a <b title="](x)">c</b>](/u)': '<a href="/u">a <b title="](x)">c</b></a>'
		'[a <https://x.y/?q=](u)>':      '[a <a href="https://x.y/?q=](u)">https://x.y/?q=](u)</a>'
		'[a](/b (t (u)))':               '[a](/b (t (u)))'
		'[a](<b<c>)':                    '[a](&lt;b<c>)'
		'<https://x.y/?a=1&amp;b=\\_>':  '<a href="https://x.y/?a=1&amp;b=\\_">https://x.y/?a=1&amp;b=\\_</a>'
		'[a] (b)':                       '[a] (b)'
		'[a](/x?a=1&amp;b=2&c=3)':       '<a href="/x?a=1&amp;b=2&amp;c=3">a</a>'
		'[a](/x "caf&eacute; &no;")':    '<a href="/x" title="café &amp;no;">a</a>'
		'[a](/x?a\\&amp;b)':             '<a href="/x?a&amp;amp;b">a</a>'
	} {
		assert render_default(src) == '<p>${want}</p>\n', src
	}
	assert render_default('![A](/i_(1).png)').contains('src="/i_(1).png"')
	assert plain('See [V](https://x.y/V_(lang)).') == 'See V.'
}

fn test_a_character_cut_short_is_accepted() {
	for src, want in {
		'*caf\xe9*':   '<em>caf\xe9</em>'
		'a *\xc3':     'a *\xc3'
		'\xe9*a*\xf0': '\xe9<em>a</em>\xf0'
	} {
		assert render_default(src) == '<p>${want}</p>\n', src.bytes().hex()
	}
}

fn test_html_blocks_that_hold_blank_lines() {
	for src, want in {
		'<!-- a\n\n*b* -->\n*c*':                '<!-- a\n\n*b* -->\n<p><em>c</em></p>\n'
		'<PRE>\na\n\n*b*\n</pre>\n\nc':          '<PRE>\na\n\n*b*\n</pre>\n<p>c</p>\n'
		'<script>a\n\nb':                        '<script>a\n\nb\n'
		'</script>\n\n*b*':                      '</script>\n<p><em>b</em></p>\n'
		'<div>a\n\n*b*\n</div>':                 '<div>a\n<p><em>b</em>\n</div></p>\n'
		'- <pre>a\n\n  *b*\n  </pre>\n- c':      '<ul>\n<li>\n<pre>a\n\n*b*\n</pre>\n</li>\n<li>c</li>\n</ul>\n'
		'a\n<!-- b\n\nc -->':                    '<p>a</p>\n<!-- b\n\nc -->\n'
		'a\n<div>*b*</div>':                     '<p>a\n<div><em>b</em></div></p>\n'
		'- <pre>a\n\n  b\n  </pre>\nc':          '<ul>\n<li>\n<pre>a\n\nb\n</pre>\n</li>\n</ul>\n<p>c</p>\n'
		'a <style>*b*</style > *c*':             '<p>a <style>*b*</style > <em>c</em></p>\n'
		'<textarea>\n\n*b*</textarea>\n*c*':     '<textarea>\n\n*b*</textarea>\n<p><em>c</em></p>\n'
		'a <b title="c > *d* <">*e*</b>':        '<p>a <b title="c > *d* <"><em>e</em></b></p>\n'
		'a <b title="c>*d*</b>':                 '<p>a &lt;b title=&rdquo;c&gt;<em>d</em></b></p>\n'
		'[a <!-- b --> c <!-- d':                '<p>[a <!-- b --> c &lt;!-- d</p>\n'
		"[a <script>f('*x*')</script> <script>": "<p>[a <script>f('*x*')</script> <script></p>\n"
		'a <b title =\t"c > d">*e*</b>':         '<p>a <b title =\t"c > d"><em>e</em></b></p>\n'
		'- <!-- a -->\nb':                       '<ul>\n<li>\n<!-- a -->\n</li>\n</ul>\n<p>b</p>\n'
		'a <!-- b > *c*\nd --> *e*':             '<p>a <!-- b > *c*\nd --> <em>e</em></p>\n'
		"a <script>f('*b*c*')</script> *d*":     "<p>a <script>f('*b*c*')</script> <em>d</em></p>\n"
	} {
		assert render_default(src) == want, src
	}
}

fn test_heading_ids() {
	for heading, id in {
		'Foo Bar 2!':                'foo-bar-2'
		'[V](https://x.y) <b>a</b>': 'vhttpsxy-bab'
		'C++ & `go_mod`':            'c-go-mod'
		'davlgd ❤️ open source':      'davlgd-open-source'
		'…or -- else?':              'or-else'
		'Été à Noël':                'été-à-noël'
		'日本語':                    '日本語'
		'🚀 Launch':                 'launch'
		'か\u3099 ア':               'か\u3099-ア'
		'ꦗꦮ।':                       'ꦗꦮ'
		'हिन्दी':                       'हिन्दी'
		'e\u0301te\u0301':           'e\u0301te\u0301'
		'❤️':                         'section'
		'?!':                        'section'
	} {
		assert render_default('## ${heading}').starts_with('<h2 id="${id}">'), heading
		assert toc_of('## ${heading}').contains('<a href="#${id}">'), heading
	}
}

fn test_repeated_headings_have_their_own_id() {
	src := '# Install\n\n## Install\n\n- ## Install\n\n> ## Install\n\n## Install 1\n\n## Install\n'
	html := render_default(src)
	ids := html.split('id="')[1..].map(it.all_before('"'))
	assert ids == ['install', 'install-2', 'install-3', 'install-4', 'install-1', 'install-5']
	assert ids.all(html.count('href="#${it}"') == 1)
	toc := toc_of(src)
	assert toc.split('href="#')[1..].map(it.all_before('"')) == ['install-2', 'install-3', 'install-1',
		'install-5']
}

fn test_only_headings_reserve_an_id() {
	for src, want in {
		'## A\n\n```\n# a 1\n```\n\n## A':                ['a', 'a-1']
		'## A\n\n> ```\n> # a 1\n> ```\n\n## A':          ['a', 'a-1']
		'## A\n\n- ```\n  # a 1\n\n## A\n\n## A 1':       ['a', 'a-2', 'a-1']
		'## A\n\n> ```\n> b\n\n## A\n\n## A 1':           ['a', 'a-2', 'a-1']
		'## A\n\n- > ```\n  > # a 1\n\n## A':             ['a', 'a-1']
		'## A\n\n#a 1\n\n<pre>\n\n# a 1\n</pre>\n\n## A': ['a', 'a-1']
		'## A\n\n- ## A\n- > ## A 1':                     ['a', 'a-2', 'a-1']
	} {
		assert render_default(src).split('id="')[1..].map(it.all_before('"')) == want, src
	}
}

fn test_heading_text() {
	for src, text in {
		'## A ##':                     'A'
		'## C#':                       'C#'
		'## C# #':                     'C#'
		'  ## A':                      'A'
		'## `code` & **bold**':        'code &amp; bold'
		'## [link](/x) *b*':           'link b'
		'## A\t#':                     'A'
		'## a ![x *y*](/i)':           'a x y'
		'## <kbd>K</kbd> &amp; \\<b>': 'K &amp; &lt;b&gt;'
	} {
		assert toc_of(src).contains('">${text}</a>'), toc_of(src)
		assert render_default(src).contains('aria-label="Permalink to ${text}"'), src
	}
	assert render_default('## C#').contains('>C#<a ')
	assert render_default('##').starts_with('<h2 id="section"><a ')
	assert toc_of('##\n\n## ![](/x)') == ''
	assert toc_of('> - ## Q') == ''
	steps := toc_of('## Step\n\n## Step\n\n- ## Step 1')
	assert steps.split('href="#')[1..].map(it.all_before('"')) == ['step', 'step-2', 'step-1']
	html := render_default('## 🎉\n\n## Section\n\n## 🎉')
	assert html.split('id="')[1..].map(it.all_before('"')) == ['section-1', 'section', 'section-2']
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
	assert word_count(plain(src)) == 6
	assert [0, 399, 400, 1000].map(reading_time(it)) == [1, 1, 2, 5]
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
	html := render('forged \x00code:0\x00 \x00id:0\x00 end\n\n```bash\nsecret\n```\n', Options{ batch: batch })
	out := highlight.fill(html, batch.run(highlight.Options{}, batch_dir()))
	assert out.contains('forged \uFFFDcode:0\uFFFD \uFFFDid:0\uFFFD end')
	assert out.count('secret') == 1
	assert !out.contains('\x00')
}

fn test_an_entity_cannot_forge_a_code_block() {
	for entity in ['&#0;', '&#x0;', '&#00;'] {
		mark := '${entity}code:0${entity}id:0${entity}'
		html := render('## ${mark}\n\n[a](/${mark} "${mark}") ![${mark}](/${mark}) <https://${mark}>\n', Options{})
		assert !html.contains('\x00'), html
	}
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

// toc_of and plain leave the code blocks alone, which would each start a process.
fn toc_of(src string) string {
	return render_document(src, Options{ batch: &highlight.Batch{} }).toc
}

fn plain(src string) string {
	return render_document(src, Options{ batch: &highlight.Batch{} }).plain
}

fn test_toc_and_plain_follow_every_code_block() {
	src := '- ```sh\n  ## comment\n  ```\n\n~~~\n```\n## code\n~~~\n\n## Real *title*\n'
	toc := toc_of(src)
	assert toc.count('<li>') == 1, toc
	assert toc.contains('Real'), toc
	assert plain(src).ends_with('## code Real title'), plain(src)
	assert plain('- a\n\t```sh\n\t# b\n\t```\n') == 'a # b'
	for closed in ['- ```sh\n\tmake\n\t```\n\n  ## Install', '* * *\n\n  ```sh\nmake\n  ```\n\n## Install'] {
		assert toc_of(closed).contains('Install'), closed
	}
	for heading in ['1. ## Setup', '- - ## Setup', '- a\n\n  ## Setup', '- a\n  1. ## Setup'] {
		assert toc_of(heading).contains('<a href="#setup">Setup</a>'), heading
		assert !plain(heading).contains('#'), plain(heading)
	}
	assert toc_of('a\n2. ## b') == ''
	assert toc_of('1. a\n  - ```sh\n    ## comment\n    ```\n') == ''
	assert toc_of('- a\n    - b\n    ```sh\n    ## comment\n    make\n    ```\n') == ''
	// Lines that look like a fence without being one.
	for text in ['1. a\n  b\n      ```\n\n## Install', '>90% a\n    ```\n\n## Install',
		'<div>\n## a\n</div>\n\n## Install', 'a\n| b |\n| --- |\n    ```\n\n## Install',
		'a\n    ```\n\n## Install', '<pre>\n```\n</pre>\n\n## Install',
		'- <pre>\n  ```\n  </pre>\n\n## Install', '- a\n      ```\n\n## Install', 'a\n2. ```\n\n## Install'] {
		assert render_default(text).contains('<h2 id="install">'), text
		assert toc_of(text).count('<li>') == 1, text
		assert plain(text).ends_with(' Install'), plain(text)
	}
	assert !toc_of('  <kbd>K</kbd>\n```\n## a\n```').contains('<li>')
	// The block ends with its item, even without a closing fence.
	for unclosed in ['- ```sh\n  make\n\n## Install\n', '1. - ```sh\n     make\n## Install\n',
		'- \n\n  ```sh\n  make\n\n## Install\n', '- \n  - \n\n  ```sh\n  make\n\n## Install\n',
		'- \n  - \n\n    ```sh\n    make\n  ## Install\n'] {
		assert toc_of(unclosed).contains('Install'), unclosed
		assert plain(unclosed) == 'make Install', plain(unclosed)
	}
}

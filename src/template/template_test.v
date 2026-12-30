module template

import time
import x.json2

fn render(src string, ctx map[string]template.Value) string {
	mut e := new()
	return e.render(src, ctx) or { panic(err) }
}

fn test_text_passthrough() {
	assert render('hello', map[string]Value{}) == 'hello'
}

fn test_simple_var() {
	mut ctx := map[string]Value{}
	ctx['name'] = Value('world')
	assert render('hello {{ name }}', ctx) == 'hello world'
}

fn test_html_escape_default() {
	mut ctx := map[string]Value{}
	ctx['x'] = Value('<a>&"\'')
	assert render('{{ x }}', ctx) == '&lt;a&gt;&amp;&#34;&#39;'
}

fn test_safe_filter_skips_escape() {
	mut ctx := map[string]Value{}
	ctx['x'] = Value('<b>raw</b>')
	assert render('{{ x | safe }}', ctx) == '<b>raw</b>'
}

fn test_lower_upper() {
	mut ctx := map[string]Value{}
	ctx['s'] = Value('Hello')
	assert render('{{ s | lower }}', ctx) == 'hello'
	assert render('{{ s | upper }}', ctx) == 'HELLO'
}

fn test_default_filter() {
	mut ctx := map[string]Value{}
	ctx['empty'] = Value('')
	assert render('{{ empty | default("fallback") }}', ctx) == 'fallback'
	ctx['present'] = Value('x')
	assert render('{{ present | default("fallback") }}', ctx) == 'x'
}

fn test_if_truthy() {
	mut ctx := map[string]Value{}
	ctx['flag'] = Value(true)
	assert render('{% if flag %}yes{% else %}no{% endif %}', ctx) == 'yes'
	ctx['flag'] = Value(false)
	assert render('{% if flag %}yes{% else %}no{% endif %}', ctx) == 'no'
}

fn test_for_list() {
	mut ctx := map[string]Value{}
	ctx['xs'] = Value([Value('a'), Value('b'), Value('c')])
	assert render('{% for x in xs %}{{ x }}-{% endfor %}', ctx) == 'a-b-c-'
}

fn test_for_with_loop_index() {
	mut ctx := map[string]Value{}
	ctx['xs'] = Value([Value('a'), Value('b'), Value('c')])
	got := render('{% for x in xs %}{{ loop.index }}:{{ x }} {% endfor %}', ctx)
	assert got == '1:a 2:b 3:c '
}

fn test_for_first_last() {
	mut ctx := map[string]Value{}
	ctx['xs'] = Value([Value('a'), Value('b'), Value('c')])
	got := render('{% for x in xs %}{% if loop.first %}[{% endif %}{{ x }}{% if loop.last %}]{% endif %}{% endfor %}', ctx)
	assert got == '[abc]', got
}

fn test_with_binding() {
	mut ctx := map[string]Value{}
	ctx['n'] = Value('NAME')
	got := render('{% with x = n %}{{ x | lower }}{% endwith %}', ctx)
	assert got == 'name'
}

fn test_compare_eq() {
	mut ctx := map[string]Value{}
	ctx['s'] = Value('foo')
	assert render('{% if s == "foo" %}Y{% else %}N{% endif %}', ctx) == 'Y'
	assert render('{% if s != "foo" %}Y{% else %}N{% endif %}', ctx) == 'N'
}

fn test_is_defined() {
	mut ctx := map[string]Value{}
	assert render('{% if x is defined %}Y{% else %}N{% endif %}', ctx) == 'N'
	assert render('{% if x is not defined %}Y{% else %}N{% endif %}', ctx) == 'Y'
	// A variable bound to none is still defined.
	ctx['x'] = none_value
	assert render('{% if x is defined %}Y{% else %}N{% endif %}', ctx) == 'Y'
}

struct CondCase {
	cond string
	want string
}

fn test_condition_operators() {
	mut ctx := map[string]Value{}
	ctx['xs'] = Value([Value('a'), Value('b')])
	ctx['i'] = Value(i64(1))
	mut m := map[string]Value{}
	m['a'] = Value('x')
	ctx['m'] = Value(m)
	for c in [
		CondCase{'xs[1] == "b"', 'Y'},
		CondCase{'xs[i] == "b"', 'Y'},
		CondCase{'m.a is defined', 'Y'},
		CondCase{'m.gone is defined', 'N'},
		CondCase{'m.gone is none', 'Y'},
		CondCase{'m.gone["x"] is none', 'Y'},
		CondCase{'m.gone[0] is none', 'Y'},
		// These two operands fail to evaluate; the tests absorb the error.
		CondCase{'missing is none', 'Y'},
		CondCase{'i.field is defined', 'N'},
		CondCase{'m["a"] == "x"', 'Y'},
		CondCase{'xs[2] is empty', 'Y'},
		CondCase{'m.a is not none', 'Y'},
		CondCase{'m.gone is empty', 'Y'},
		CondCase{'xs is not empty', 'Y'},
		CondCase{'m.a is string', 'Y'},
		CondCase{'i is not string', 'Y'},
		CondCase{'i is number', 'Y'},
		CondCase{'m.a is number', 'N'},
		CondCase{'xs is list', 'Y'},
		CondCase{'m is list', 'N'},
		CondCase{'m is map', 'Y'},
		CondCase{'xs is map', 'N'},
		CondCase{'i < 1', 'N'},
		CondCase{'i <= 0', 'N'},
		CondCase{'i <= 1', 'Y'},
		CondCase{'i <= 2', 'Y'},
		CondCase{'2 > i', 'Y'},
		CondCase{'i > 1', 'N'},
		CondCase{'i >= 1', 'Y'},
		CondCase{'i >= 2', 'N'},
		CondCase{'not i == 2', 'Y'},
		CondCase{'i == 1 and i < 2', 'Y'},
		CondCase{'i == 1 and i == 2', 'N'},
		CondCase{'i == 2 or i == 1', 'Y'},
		CondCase{'i == 2 or i == 3', 'N'},
		// `missing` is undefined: evaluating it would fail the render.
		CondCase{'i == 2 and missing', 'N'},
		CondCase{'i == 1 or missing', 'Y'},
		CondCase{'not (i == 2 or xs[0] == "b") and "a" in xs', 'Y'},
	] {
		got := render('{% if ' + c.cond + ' %}Y{% else %}N{% endif %}', ctx)
		assert got == c.want, c.cond
	}
}

fn test_in_membership() {
	mut ctx := map[string]Value{}
	ctx['xs'] = Value([Value('a'), Value('b')])
	assert render('{% if "a" in xs %}Y{% else %}N{% endif %}', ctx) == 'Y'
	assert render('{% if "z" in xs %}Y{% else %}N{% endif %}', ctx) == 'N'
}

fn test_truncate() {
	mut ctx := map[string]Value{}
	ctx['s'] = Value('abcdefghij')
	assert render('{{ s | truncate(4) }}', ctx) == 'abcd…'
	ctx['n'] = Value(Decimal{
		text: '4.0'
	})
	assert render('{{ s | truncate(n) }}', ctx) == 'abcd…'
	for n, want in {
		0: '…'
		1: 'é…'
		2: 'ét…'
		3: 'été'
		4: 'été'
	} {
		assert render('{{ "été" | truncate(${n}) }}', ctx) == want
	}
	mut e := new()
	if got := e.render('{{ s | truncate(n) }}', {
		's': Value('abc')
		'n': Value(i64(-1))
	})
	{
		assert false, got
	} else {
		assert err.msg().contains('truncate: the length cannot be negative'), err.msg()
	}
}

fn test_length_counts_characters() {
	assert render('{{ "été 日本" | length }} {{ "" | length }} {{ xs | length }}', {
		'xs': Value([Value('é')])
	}) == '6 0 1'
	assert render('{{ s | length }}', {
		's': Value(SafeString{
			value: 'été'
		})
	}) == '3'
}

fn test_jsonify_can_be_embedded_in_a_script() {
	text := '</script><!-- & "é"'
	json := jsonify(Value({
		text: Value(text)
	}))
	assert json == r'{"\u003c/script>\u003c!-- & \"é\"":"\u003c/script>\u003c!-- & \"é\""}'
	assert json2.decode[map[string]string](json)![text] == text
}

fn test_slugify() {
	mut ctx := map[string]Value{}
	ctx['s'] = Value('Hello World!')
	assert render('{{ s | slugify }}', ctx) == 'hello-world'
}

fn test_join() {
	mut ctx := map[string]Value{}
	ctx['xs'] = Value([Value('a'), Value('b'), Value('c')])
	assert render('{{ xs | join(", ") }}', ctx) == 'a, b, c'
}

fn test_printf_padding() {
	mut ctx := map[string]Value{}
	ctx['n'] = Value(i64(7))
	assert render('{{ n | printf("%02d") }}', ctx) == '07'
}

fn test_field_access_on_map() {
	mut user := map[string]Value{}
	user['name'] = Value('alice')
	mut ctx := map[string]Value{}
	ctx['user'] = Value(user)
	assert render('{{ user.name }}', ctx) == 'alice'
}

fn test_field_access_on_object() {
	getter := fn (field string) ?Value {
		if field == 'title' {
			return Value('My Page')
		}
		return none
	}
	mut ctx := map[string]Value{}
	ctx['page'] = Value(Object{
		name:   'page'
		getter: getter
	})
	assert render('{{ page.title }}', ctx) == 'My Page'
	assert render('{% if page.titel is defined %}yes{% else %}no{% endif %}', ctx) == 'no'
	ctx['xs'] = Value([Value('a')])
	ctx['m'] = Value({
		'k': Value('v')
	})
	assert render('{{ m.other }}{{ m["other"] }}{{ m.other.deeper }}', ctx) == ''
	mut e := new()
	for src, want in {
		'\n  {{ page.titel }}':                        'page has no field "titel" (at 2:11)'
		'{% if page.titel %}{% endif %}':              'page has no field "titel" (at 1:12)'
		'{% if page.title.url is none %}{% endif %}':  'a string has no fields (at 1:18)'
		'{% if post.title is none %}{% endif %}':      'variable "post" is undefined (at 1:7)'
		'{% if page.titel is none %}{% endif %}':      'page has no field "titel" (at 1:12)'
		'{% if page.titel is not none %}{% endif %}':  'page has no field "titel" (at 1:12)'
		'{{ page["titel"] }}':                         'page has no field "titel" (at 1:8)'
		'{{ page.titel | default("x") }}':             'page has no field "titel" (at 1:9)'
		'{% for x in xs %}{{ loop.idx }}{% endfor %}': 'loop has no field "idx" (at 1:26)'
		'{{ page.title.length }}':                     'a string has no fields (at 1:15)'
	} {
		if got := e.render(src, ctx) {
			assert false, '${src} gives ${got}'
		} else {
			assert err.msg().ends_with(want), err.msg()
		}
	}
}

fn test_comments_dropped() {
	assert render('a{# comment #}b', map[string]Value{}) == 'ab'
}

fn test_whitespace_control() {
	got := render('a   {{- "x" -}}   b', map[string]Value{})
	assert got == 'axb', got
}

fn test_undefined_var_errors() {
	mut e := new()
	if _ := e.render('{{ missing }}', map[string]Value{}) {
		assert false, 'expected error for undefined variable'
	} else {
		assert err.msg().contains('missing'), err.msg()
	}
}

fn test_unknown_filter_errors() {
	mut e := new()
	mut ctx := map[string]Value{}
	ctx['x'] = Value('a')
	if _ := e.render('{{ x | nope }}', ctx) {
		assert false, 'expected error for unknown filter'
	} else {
		assert err.msg().contains('nope'), err.msg()
		assert err.msg().ends_with(' (at 1:1)'), err.msg()
	}
}

fn test_v_shortcode_no_body_with_args() {
	mut e := new()
	e.register_shortcode('greet', fn (ctx ShortcodeContext, args map[string]template.Value) !string {
		who := to_string(args['who'] or { Value('world') })
		return 'hello ${who}'
	})
	got := e.render('{% shortcode greet who="alice" %}', map[string]Value{}) or { panic(err) }
	assert got == 'hello alice', got
}

fn test_v_shortcode_with_body() {
	mut e := new()
	e.register_shortcode('shout', fn (ctx ShortcodeContext, args map[string]template.Value) !string {
		return '<strong>${ctx.body}</strong>'
	})
	got := e.render('{% shortcode shout %}hi{% endshortcode %}', map[string]Value{}) or {
		panic(err)
	}
	assert got == '<strong>hi</strong>', got
}

fn test_v_shortcode_args_evaluated_in_scope() {
	mut e := new()
	e.register_shortcode('echo', fn (ctx ShortcodeContext, args map[string]template.Value) !string {
		return to_string(args['msg'] or { Value('') })
	})
	mut ctx := map[string]Value{}
	ctx['name'] = Value('bob')
	got := e.render('{% shortcode echo msg=name %}', ctx) or { panic(err) }
	assert got == 'bob', got
}

fn test_html_fallback_shortcode() {
	mut e := new()
	// Pre-populate the partials cache so load_template doesn't hit disk.
	e.partials['shortcodes/note.html'] = '<aside class="note">{{ args.text }}: {{ body | safe }}</aside>'
	got := e.render('{% shortcode note text="warn" %}careful{% endshortcode %}', map[string]Value{}) or {
		panic(err)
	}
	assert got == '<aside class="note">warn: careful</aside>', got
}

fn test_v_shortcode_wins_over_html_fallback() {
	mut e := new()
	e.partials['shortcodes/dup.html'] = 'HTML version'
	e.register_shortcode('dup', fn (ctx ShortcodeContext, args map[string]template.Value) !string {
		return 'V version'
	})
	got := e.render('{% shortcode dup %}', map[string]Value{}) or { panic(err) }
	assert got == 'V version', got
}

fn test_errors_of_a_shortcode_name_its_file() {
	for src, want in {
		'a\n\n{{ page.titel }}': 'eval "shortcodes/bad.html": page has no field "titel" (at 3:9)'
		'{% if %}':              'parse "shortcodes/bad.html": '
	} {
		mut e := new()
		e.partials['shortcodes/bad.html'] = src
		e.render('{% shortcode bad %}', {
			'page': Value(Object{
				name:   'page'
				getter: fn (_ string) ?Value {
					return none
				}
			})
		}) or {
			assert err.msg().contains(want), err.msg()
			continue
		}
		assert false, 'accepted ${src}'
	}
}

fn test_unknown_shortcode_errors() {
	mut e := new()
	if _ := e.render('{% shortcode nope %}', map[string]Value{}) {
		assert false, 'expected error for unknown shortcode'
	} else {
		assert err.msg().contains('nope'), err.msg()
	}
}

fn test_html_fallback_shortcode_sees_body_as_safe() {
	mut e := new()
	// body is exposed as SafeString so `{{ body }}` (without `| safe`) doesn't
	// double-escape pre-rendered HTML produced inside the shortcode block.
	e.partials['shortcodes/wrap.html'] = '<div>{{ body }}</div>'
	got := e.render('{% shortcode wrap %}<b>x</b>{% endshortcode %}', map[string]Value{}) or {
		panic(err)
	}
	assert got == '<div><b>x</b></div>', got
}

fn test_slugify_table() {
	cases := {
		'Rust':                                                                           'rust'
		'already-a-slug-2':                                                               'already-a-slug-2'
		'Hello, World!':                                                                  'hello-world'
		' a  -  b_c\td ':                                                                 'a-b-c-d'
		'node.js':                                                                        'nodejs'
		'CI/CD':                                                                          'cicd'
		'C':                                                                              'c'
		'C++':                                                                            'cplusplus'
		'C#':                                                                             'csharp'
		'C++17':                                                                          'cplusplus17'
		'C# & F#':                                                                        'csharp-fsharp'
		'a+b':                                                                            'ab'
		'issue #1':                                                                       'issue-1'
		'Été à Paris':                                                                    'ete-a-paris'
		'E\u0301te\u0301':                                                                'ete'
		'Straße, œuf, Łódź':                                                              'strasse-oeuf-lodz'
		'Tiếng Việt':                                                                     'tieng-viet'
		'日本':                                                                           '日本'
		'東京、大阪。':                                                                   '東京大阪'
		'❤\ufe0f Love':                                                                   'love'
		'Привет, Мир':                                                                    'привет-мир'
		'l’œuvre — « deux »':                                                             'loeuvre-deux'
		'Nǐ hǎo':                                                                         'ni-hao'
		'Ni\u030c ha\u030co':                                                             'ni-hao'
		'ẅ ṣ ḥ ǿ':                                                                        'w-s-h-o'
		'Йога':                                                                           'йога'
		'И\u0306ога':                                                                     'йога'
		'Αθήνα':                                                                          'αθήνα'
		'Αθη\u0301να':                                                                    'αθήνα'
		'ι\u0308\u0301':                                                                  'ΐ'
		'Qualité+':                                                                       'qualiteplus'
		'Qualite\u0301+':                                                                 'qualiteplus'
		'か\u3099ハ\u309a':                                                               'がパ'
		'\u1112\u1161\u11ab\u1100\u1173\u11af':                                           '한글'
		'한글':                                                                           '한글'
		'ӑӗӛӫӳ':                                                                          'ӑӗӛӫӳ'
		'а\u0306е\u0306ә\u0308ө\u0308у\u030b':                                            'ӑӗӛӫӳ'
		'µC':                                                                             'µc'
		'\U0001f3f4\U000e0067\U000e0062\U000e0065\U000e006e\U000e0067\U000e007f':         ''
		'\U0001f3f4\U000e0067\U000e0062\U000e0065\U000e006e\U000e0067\U000e007f England': 'england'
		'🚀':                                                                             ''
		'🚀 Launch':                                                                      'launch'
		'!!!':                                                                            ''
		'':                                                                               ''
	}
	for name, want in cases {
		assert slugify(name) == want, name
		assert render('{{ s | slugify }}', {
			's': Value(name)
		}) == want, name
	}
}

fn test_missing_date_is_falsy_and_prints_nothing() {
	ctx := {
		'd': Value(DateValue{})
	}
	for src in ['{{ d }}', '{{ d | format_date("Jan 2, 2006") }}',
		'{{ d | format_date("Monday 2 January 06 15:04") }}', '{% if d %}set{% endif %}'] {
		assert render(src, ctx) == '', src
	}
	assert render('{% if d is empty %}none{% endif %}', ctx) == 'none'
	assert render('{{ d | default("undated") }}', ctx) == 'undated'
}

fn test_date_is_truthy_and_formatted() {
	ctx := {
		'd': Value(DateValue{
			t: time.new(year: 2026, month: 1, day: 2)
		})
	}
	assert render('{% if d %}{{ d | format_date("Jan 2, 2006") }}{% endif %}', ctx) == 'Jan 2, 2026'
}

fn test_format_date_converts_to_utc_when_it_prints_a_zone() {
	date := time.parse_iso8601('2026-01-02T01:30:00+02:00')!
	assert format_date(date, rfc3339) == '2026-01-01T23:30:00Z'
	assert format_date(date, rfc1123) == 'Thu, 01 Jan 2026 23:30:00 +0000'
	assert format_date(date, '2 Jan 15:04 MST') == '1 Jan 23:30 UTC'
	assert format_date(date, '2006-01-02T15:04:05Z') == '2026-01-01T23:30:00Z'
	assert format_date(date, '15:04 -07:00') == '23:30 +00:00'
	assert format_date(date, '2 Jan 15:04') == '2 Jan 01:30'
	assert format_date(time.parse_iso8601('0026-01-02')!, rfc3339) == '0026-01-02T00:00:00Z'
}

fn test_format_number() {
	for text, want in {
		'1234.50':  '1,234.50'
		'-12345.6': '-12,345.6'
		'+1000.':   '+1,000.'
		'.5':       '.5'
		'1.5e3':    '1,500'
		'1.5e10':   '15,000,000,000'
		'1.2345e2': '123.45'
		'2.5e-1':   '0.25'
		'-1e6':     '-1,000,000'
	} {
		assert render('{{ d | format_number }}', {
			'd': Value(Decimal{
				text: text
			})
		}) == want, text
	}
	assert render('{{ n | format_number }} {{ "1234.5" | format_number }}', {
		'n': Value(i64(-3000000000))
	}) == '-3,000,000,000 1,234'
}

fn test_a_decimal_is_an_index() {
	assert render('{{ xs[n] }}', {
		'xs': Value([Value('a'), Value('b')])
		'n':  Value(Decimal{
			text: '1.0'
		})
	}) == 'b'
}

fn test_decimals_are_numbers_printed_as_written() {
	ctx := {
		'd': Value(Decimal{
			text: '4.50'
		})
		'z': Value(Decimal{
			text: '0.0'
		})
		'n': Value(i64(5))
	}
	assert render('{{ d }} {{ d | jsonify }} {{ d | printf("%d") }}', ctx) == '4.50 4.5 4'
	assert render('{% if d >= 4 and d < n and d != n %}yes{% endif %}', ctx) == 'yes'
	assert render('{% if n >= d and n == f and f == n and f == f %}yes{% endif %}', {
		'n': Value(i64(5))
		'd': Value(Decimal{
			text: '4.5'
		})
		'f': Value(Decimal{
			text: '5.0'
		})
	}) == 'yes'
	assert jsonify(Value(Decimal{
		text: '1e999'
	})) == '"1e999"'
	assert render('{% if d is number %}yes{% endif %}{% if z %}no{% endif %}', ctx) == 'yes'
}

fn test_plainify_only_removes_tags() {
	mut e := new()
	for src, want in {
		'<p>Hi <b>there</b></p>':       'Hi there'
		'a < b, c > d <br> e':          'a < b, c > d  e'
		'<!-- a > b -->c<!DOCTYPE x>d': 'cd'
		'1 <2 <b and more':             '1 <2 < b and more'
		'<':                            '<'
		// Used with `safe`, the result must not hold a tag.
		'<<b>script>x<<b>/script>':     '< script>x< /script>'
		'<img src=x onerror=alert(1) ': '< img src=x onerror=alert(1) '
		'<?php a':                      '< ?php a'
		'<b title="a > b" c>K</b>':     'K'
		"<b title = '>'>K</b>":         'K'
		'<b title="a>K</b> "c':         'K "c'
		'a "b" <b>"c</b> > d="':        'a "b" "c > d="'
		'<?php a ?>b':                  'b'
		'<<b>!--':                      '< !--'
	} {
		got := e.render('{{ s | plainify | safe }}', {
			's': Value(src)
		})!
		assert got == want, src
	}
}

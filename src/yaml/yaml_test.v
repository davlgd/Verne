module yaml

fn must_get(m map[string]Value, k string) Value {
	return m[k] or { panic('missing key: ${k}') }
}

fn test_simple_scalars() {
	out := parse('a: 1\nb: hello\nc: "with: colon"\n') or { panic(err) }
	assert must_get(out, 'a') == Value(i64(1))
	assert must_get(out, 'b') == Value('hello')
	assert must_get(out, 'c') == Value('with: colon')
}

fn test_booleans() {
	out := parse('x: true\ny: NO\nz: On\n') or { panic(err) }
	assert must_get(out, 'x') == Value(Boolean{ value: true, text: 'true' })
	assert must_get(out, 'y') == Value(Boolean{ value: false, text: 'NO' })
	assert must_get(out, 'z') == Value(Boolean{ value: true, text: 'On' })
}

fn test_floats() {
	out := parse('a: 1.5\nb: -0.25\nc: 1e3\n') or { panic(err) }
	assert must_get(out, 'a') == Value(Decimal{ text: '1.5' })
	assert must_get(out, 'b') == Value(Decimal{ text: '-0.25' })
	assert must_get(out, 'c') == Value(Decimal{ text: '1e3' })
}

fn test_block_list() {
	src := 'tags:\n  - foo\n  - bar\n  - "baz: 1"\n'
	out := parse(src) or { panic(err) }
	tags := must_get(out, 'tags').as_list() or { panic('not list') }
	assert tags.len == 3
	assert tags[0] == Value('foo')
	assert tags[1] == Value('bar')
	assert tags[2] == Value('baz: 1')
}

fn test_nested_map() {
	src := 'params:\n  handle: davlgd\n  author:\n    name: David\n    twitter: "@d"\n'
	out := parse(src) or { panic(err) }
	params := must_get(out, 'params').as_map() or { panic('not map') }
	author := must_get(params, 'author').as_map() or { panic('not map') }
	assert must_get(author, 'name') == Value('David')
	assert must_get(author, 'twitter') == Value('@d')
}

fn test_block_literal() {
	src := 'about: |\n  line one\n  line two\n'
	out := parse(src) or { panic(err) }
	assert must_get(out, 'about') == Value('line one\nline two\n')
}

fn test_block_folded() {
	src := 'about: >\n  line one\n  line two\n'
	out := parse(src) or { panic(err) }
	assert must_get(out, 'about') == Value('line one line two')
}

fn test_comments() {
	src := '# leading comment\na: 1 # inline\nb: "with # hash"\n'
	out := parse(src) or { panic(err) }
	assert must_get(out, 'a') == Value(i64(1))
	assert must_get(out, 'b') == Value('with # hash')
}

fn test_url_value_with_colon() {
	src := 'baseURL: https://example.com/\n'
	out := parse(src) or { panic(err) }
	assert must_get(out, 'baseURL') == Value('https://example.com/')
}

fn test_frontmatter_typical() {
	src := 'author: davlgd
pubDatetime: 2024-01-17T13:37:00Z
title: "asitop: monitor your Apple Silicon SoC"
description: How low is it?
tags:
  - Apple
  - macOS
ogImage: /images/cover.webp
'
	out := parse(src) or { panic(err) }
	assert must_get(out, 'author') == Value('davlgd')
	assert must_get(out, 'pubDatetime') == Value('2024-01-17T13:37:00Z')
	assert must_get(out, 'title') == Value('asitop: monitor your Apple Silicon SoC')
	assert must_get(out, 'description') == Value('How low is it?')
	assert must_get(out, 'ogImage') == Value('/images/cover.webp')
	tags := must_get(out, 'tags').as_list() or { panic('not list') }
	assert tags.len == 2
	assert tags[0] == Value('Apple')
}

fn test_empty_value() {
	out := parse('a:\nb: 1\n') or { panic(err) }
	assert must_get(out, 'a') == Value('')
	assert must_get(out, 'b') == Value(i64(1))
}

fn test_list_of_maps_inline_first_key() {
	src := 'people:\n  - name: alice\n    age: 30\n  - name: bob\n    age: 40\n'
	out := parse(src) or { panic(err) }
	people := must_get(out, 'people').as_list() or { panic('not list') }
	assert people.len == 2
	a := people[0].as_map() or { panic('not map') }
	assert must_get(a, 'name') == Value('alice')
	assert must_get(a, 'age') == Value(i64(30))
	b := people[1].as_map() or { panic('not map') }
	assert must_get(b, 'name') == Value('bob')
}

fn test_empty_input() {
	out := parse('') or { panic(err) }
	assert out.len == 0
}

fn test_only_comments() {
	out := parse('# only\n# comments\n') or { panic(err) }
	assert out.len == 0
}

fn test_integers_keep_their_text() {
	m := parse('a: 42\nb: 007\nc: +1\nd: -3\ne: 0\n')!
	assert m['a'] or { Value('') } == Value(i64(42))
	assert m['b'] or { Value('') } == Value('007')
	assert m['c'] or { Value('') } == Value('+1')
	assert m['d'] or { Value('') } == Value(i64(-3))
	assert m['e'] or { Value('') } == Value(i64(0))
}

fn test_an_exponent_needs_digits_on_both_sides() {
	for text in ['E', 'e5', 'E30', '3E', '3e+', '.', '-.', '.e5'] {
		m := parse('a: ${text}\n')!
		assert m['a'] or { Value('') } == Value(text), text
	}
	for text in ['1.5', '3e2', '1.5E1', '.5'] {
		m := parse('a: ${text}\n')!
		assert m['a'] or { Value('') } == Value(Decimal{ text: text }), text
	}
}

fn test_list_at_the_column_of_its_key() {
	m := parse('tags:\n- a\n- b\ndate: 2026-04-12\nnested:\n  list:\n  - c\n  after: d\nitems:\n- name: e\n  subs:\n  - f\n- name: g\nend: h\n')!
	assert m['tags'] or { Value('') } == Value([Value('a'), Value('b')])
	assert m['date'] or { Value('') } == Value('2026-04-12')
	assert m['nested'] or { Value('') } == Value({
		'list':  Value([Value('c')])
		'after': Value('d')
	})
	assert m['items'] or { Value('') } == Value([Value({
		'name': Value('e')
		'subs': Value([Value('f')])
	}), Value({
		'name': Value('g')
	})])
	assert m['end'] or { Value('') } == Value('h')
}

fn test_a_list_without_key_is_an_error() {
	for src in ['- a\nb: c\n', 'a: b\n- c\nd: e\n', 'a:\n  b: c\n- d\n'] {
		parse(src) or {
			assert err.msg().contains('at line'), err.msg()
			continue
		}
		assert false, 'accepted ${src}'
	}
}

fn test_text_of_scalars() {
	m := parse('a: no\nb: 1.10\nc: 2026\nd: text\ne: null\nf:\n  - x\n')!
	assert m.values().map(it.text_or('-')) == ['no', '1.10', '2026', 'text', '', '-']
	assert m.values().map(it.str_or('-')) == ['-', '1.10', '2026', 'text', '', '-']
}

fn test_flow_lists_and_maps() {
	m := parse('a: [go, "b, c", \'it\'\'s\', 1, no, https://x.y/z, don\'t]\nb: {tag: tags, "k": [x, {y: 1.5}], n: }\nc: []\nd: {}\ne: [a, b,] # end\nf:\n  - [x]\n  - {title: T, url: /t/}\n')!
	assert m['a'] or { Value('') } == Value([Value('go'), Value('b, c'), Value("it's"), Value(i64(1)),
		Value(Boolean{
			text: 'no'
		}), Value('https://x.y/z'), Value("don't")])
	assert m['b'] or { Value('') } == Value({
		'tag': Value('tags')
		'k':   Value([Value('x'), Value({
			'y': Value(Decimal{
				text: '1.5'
			})
		})])
		'n':   Value('')
	})
	assert m['c'] or { Value('') } == Value([]Value{})
	assert m['d'] or { Value('') } == Value(map[string]Value{})
	assert m['e'] or { Value('') } == Value([Value('a'), Value('b')])
	assert m['f'] or { Value('') } == Value([Value([Value('x')]), Value({
		'title': Value('T')
		'url':   Value('/t/')
	})])
}

fn test_flow_values_under_their_key() {
	m := parse('a:\n  {x: 1, y: [2]}\nb:\n  [c, d]\nc:\n  -\n    [e]\nd: end\n')!
	assert m['a'] or { Value('') } == Value({
		'x': Value(i64(1))
		'y': Value([Value(i64(2))])
	})
	assert m['b'] or { Value('') } == Value([Value('c'), Value('d')])
	assert m['c'] or { Value('') } == Value([Value([Value('e')])])
	assert m['d'] or { Value('') } == Value('end')
}

fn test_quotes_and_nesting_in_flow_lists() {
	m := parse('a: [\'\'\'tis\', \'a\'\'\'\'b\', \'\'\'\', "\\"]", don\'t] # c\nb: [[[[x]]]]\n')!
	assert m['a'] or { Value('') } == Value([Value("'tis"), Value("a''b"), Value("'"), Value('"]'),
		Value("don't")])
	assert m['b'] or { Value('') } == Value([Value([Value([Value([Value('x')])])])])
}

fn test_text_refuses_lists_and_maps() {
	m := parse('a: no\nb: [WIP]\nc: {d: e}\n')!
	assert m['a'] or { Value('') }.text()! == 'no'
	for key in ['b', 'c'] {
		if _ := m[key] or { Value('') }.text() {
			assert false, 'accepted ${key}'
		}
	}
}

fn test_text_that_starts_with_a_bracket() {
	for text in ['[WIP] a title', '[a](b) and [c]', '[ ] todo'] {
		assert parse('a: ${text}\n')!['a'] or { Value('') } == Value(text), text
	}
}

fn test_broken_flow_values_are_errors() {
	for text, want in {
		'[a, b':        'is not closed on its line'
		'[a,\n  b]':    'is not closed on its line'
		'{a: b':        'is not closed on its line'
		'[':            'is not closed on its line'
		'[a, "b]':      'a quote is not closed'
		'["':           'a quote is not closed'
		'[a,, b]':      'an entry is empty'
		'["a" b]':      'expected `,` or `]` before `b]`'
		'[a: b, c]':    'expected `,` or `]` before `: b, c]`'
		'[a: b] c':     'expected `,` or `]` before `: b] c`'
		'{a: b: c}':    'expected `,` or `}` before `: c}`'
		'{a}':          'expected `key: value`'
		'{a: b}}':      'unexpected `}` after'
		'{a: b} c':     'unexpected `c` after'
		'"a" and "b"':  'unexpected `and "b"` after the closing quote'
		"'a' b":        'unexpected `b` after the closing quote'
		'"abc # note':  'a quote is not closed'
		"'tis":         'a quote is not closed'
		'[a]]':         'unexpected `]` after'
		'[a], b':       'unexpected `, b` after'
		'['.repeat(99): 'nested too deeply'
	} {
		parse('x: 1\nkey: ${text}\n') or {
			assert err.msg().contains(want) && err.msg().contains('at line 2: "key: '), err.msg()
			continue
		}
		assert false, 'accepted ${text}'
	}
	parse('key: ${'['.repeat(100_000)}') or { return }
	assert false
}

fn test_keys_at_another_column_are_errors() {
	for text, line in {
		'a:\n  {b: 1}\n  title: x\n':    3
		'a:\n    {b: 1}\n  title: x\n':  3
		'a:\n  [b]\n    c: 1\n':         3
		'a:\n  - \n    [b]\n    c: 1\n': 4
		'a: {b: 1}\n  c: 2\n':           2
		'a: x\n\n  b: y\n':              3
		'a:\n    b: 1\n  c: 2\n':        3
		'  a: 1\nb: 2\n':                2
		'a:\n  - b: 1\n     c: 2\n':     3
		'a:\n  -   b: 1\n    c: 2\n':    3
		'a: |\n    text\n  b: 2\n':      3
		'a:\n  - b\n    c\n':            3
	} {
		parse(text) or {
			assert err.msg().contains('yaml: unexpected indentation at line ${line}: '), '${text}: ${err}'
			continue
		}
		assert false, 'accepted ${text}'
	}
	assert parse('a:\n  [b]\nc:\n  -\n    [d]\n  - e\n')! == {
		'a': Value([Value('b')])
		'c': Value([Value([Value('d')]), Value('e')])
	}
}

fn test_the_first_key_of_an_item_gives_the_column() {
	assert parse('l:\n-   a:\n      {x: 1}\n    b: 2\n-   a:\n    b: 2\n- a:\n   c: 3\n')! == {
		'l': Value([
			Value({
				'a': Value({
					'x': Value(i64(1))
				})
				'b': Value(i64(2))
			}),
			Value({
				'a': Value('')
				'b': Value(i64(2))
			}),
			Value({
				'a': Value({
					'c': Value(i64(3))
				})
			}),
		])
	}
}

fn test_block_scalars_end_below_the_column_of_their_text() {
	assert parse('p:\n  a: |\n      text\n    # note\n  b: >\n      one\n    # note\n  c: x\n')! == {
		'p': Value({
			'a': Value('text\n')
			'b': Value('one')
			'c': Value('x')
		})
	}
}

fn test_block_scalar_indicators() {
	for indicator, want in {
		'|':  'x\ny\n'
		'|-': 'x\ny\n'
		'|+': 'x\ny\n'
		'>':  'x y'
		'>-': 'x y'
		'>+': 'x y'
	} {
		assert parse('a: ${indicator}\n  x\n  y\nb: 1\n')! == {
			'a': Value(want)
			'b': Value(i64(1))
		}, indicator
	}
}

fn test_text_after_the_quotes_of_a_key_is_an_error() {
	for text in ['"Foo" and "Bar": the sequel', '- "Foo" and "Bar": the sequel', "'a' b: 1"] {
		parse('l:\n  ${text}\n') or {
			assert err.msg().contains('after the closing quote'), err.msg()
			assert err.msg().contains('at line 2: "'), err.msg()
			continue
		}
		assert false, 'accepted ${text}'
	}
}

fn test_block_scalars_are_text() {
	m := parse('a: | # note\n\n  Run "make # all" first\n  # title\n\n\n    code: 1\n\n# note\nb: >\n  one # 1\n  two\n\n  three\nc:\n  - d: |\n      x # y\n    e: 1\nf: |\n')!
	assert m == {
		'a': Value('\nRun "make # all" first\n# title\n\n\n  code: 1\n')
		'b': Value('one # 1 two\nthree')
		'c': Value([
			Value({
				'd': Value('x # y\n')
				'e': Value(i64(1))
			}),
		])
		'f': Value('')
	}
}

fn test_keys_that_start_with_a_bracket() {
	want := Value({
		'[x]': Value('one')
		'y':   Value('two')
	})
	assert parse('a:\n  [x]: one\n  y: two\nb:\n  - [x]: one\n    y: two\n')! == {
		'a': want
		'b': Value([want])
	}
}

fn test_indentation_with_tabs() {
	assert parse('tags:\n\t- a\n\t- bcd\nm:\n\tk: v\n')! == {
		'tags': Value([Value('a'), Value('bcd')])
		'm':    Value({
			'k': Value('v')
		})
	}
}

fn test_quotes_inside_a_text_are_characters() {
	for text, want in {
		"15'' laptop":             Value("15'' laptop")
		"Summer of '69":           Value("Summer of '69")
		'a "b':                    Value('a "b')
		"[rock 'n roll, go]":      Value([Value("rock 'n roll"), Value('go')])
		'[\'a # b\', "c, #" ]':    Value([Value('a # b'), Value('c, #')])
		'{"a":\'b # c\', d: "#"}': Value({
			'a': Value('b # c')
			'd': Value('#')
		})
		"[x] 'a":                  Value("[x] 'a")
	} {
		assert parse('k: ${text} # note\n')! == {
			'k': want
		}, text
		assert parse('k:\n  - ${text} # note\n')! == {
			'k': Value([want])
		}, text
	}
	assert parse("the '90s: 1\n15'' laptop: yes # x\nl:\n  - 'a: b' # c\n  - 'd # e': f\n")! == {
		"the '90s":    Value(i64(1))
		"15'' laptop": Value(Boolean{ value: true, text: 'yes' })
		'l':           Value([Value('a: b'), Value({
			'd # e': Value('f')
		})])
	}
}

fn test_a_quote_inside_a_text_does_not_protect_a_comment() {
	assert parse('c: Album: \'90s hits # draft\nd:\n  - say "a: b"\n')! == {
		'c': Value("Album: '90s hits")
		'd': Value([Value({
			'say "a': Value('b"')
		})])
	}
	assert parse('a: Use "make # all" first\nb: \'Use "make # all" first\'\n')! == {
		'a': Value('Use "make')
		'b': Value('Use "make # all" first')
	}
}

fn test_quotes_only_open_a_text() {
	m := parse('a: don\'t # c\nl\'été: 1\nb: \'it\'\'s # x\' # c\n"k: \\" # 1": "y \\" # z" # c\nc: "\\\\" # d\n')!
	assert m == {
		'a':        Value("don't")
		"l'été":    Value(i64(1))
		'b':        Value("it's # x")
		'k: " # 1': Value('y " # z')
		'c':        Value('\\')
	}
}

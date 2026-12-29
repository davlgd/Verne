module render

import time

fn test_summary_html_stops_after_two_paragraphs() {
	assert summary_html('<p>a</p>\n<p>b</p>\n<p>c</p>\n') == '<p>a</p>\n<p>b</p>'
	assert summary_html('<p>a</p>\n') == '<p>a</p>\n'
	assert summary_html('') == ''
}

fn test_summary_html_never_cuts_a_list() {
	list := '<ol start="2">\n<li>\n<p>b</p>\n<ul>\n<li>c</li>\n</ul>\n</li>\n<li>\n<p>d</p>\n</li>\n</ol>'
	assert summary_html('<p>a</p>\n${list}\n<p>e</p>\n') == '<p>a</p>\n${list}'
	assert summary_html('<p>a</p>\n<ul>\n<li><p>unclosed</p>') == '<p>a</p>\n<ul>\n<li><p>unclosed</p>'
}

fn test_summary_html_is_linear() {
	step := '<li>\n<p>a</p>\n<ul>\n<li>b</li>\n</ul>\n</li>\n'
	list := '<ol>\n${step.repeat(50_000)}</ol>'
	watch := time.new_stopwatch()
	assert summary_html('<p>a</p>\n${list}\n<p>e</p>\n') == '<p>a</p>\n${list}'
	assert watch.elapsed().seconds() < 5
}

fn test_encode_non_ascii() {
	assert encode_non_ascii('https://a.b/tags/日/?q=1') == 'https://a.b/tags/%E6%97%A5/?q=1'
	assert encode_non_ascii('https://a.b/c d/') == 'https://a.b/c d/'
}

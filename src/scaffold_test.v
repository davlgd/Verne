module main

import yaml

fn test_the_config_of_a_new_site_keeps_the_texts() {
	for text in ['Yes', 'no', 'null', '~', '[x]', 'a # b', 'say "hi"', 'Blog'] {
		doc := yaml.parse(scaffold_config(text, text, text, text, text))!
		missing := yaml.Value('missing')
		params := (doc['params'] or { missing }).as_map() or { panic(text) }
		for key in ['title', 'theme', 'baseURL', 'locale'] {
			assert doc[key] or { missing } == yaml.Value(text), '${key}: ${text}'
		}
		assert params['tagline'] or { missing } == yaml.Value(text), text
	}
}

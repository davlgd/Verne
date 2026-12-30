module main

import os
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

fn test_new_sites_get_the_theme_of_vernestart() {
	theme := os.join_path(@VMODROOT, 'examples', 'vernestart', 'themes', 'default')
	files := scaffold_theme_files()
	for path, text in files {
		assert text == os.read_file(os.join_path(theme, path))!, path
	}
	in_example := os.walk_ext(theme, '').filter(!os.file_name(it).starts_with('.'))
	for path in in_example {
		assert path.trim_string_left(theme + os.path_separator) in files, path
	}
	assert in_example.len == files.len
}

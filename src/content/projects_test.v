module content

import config
import crypto.sha256
import os

const repos = '[
	{"name": "updated", "description": "d", "language": "V", "created_at": "2020-01-01T00:00:00Z", "updated_at": "2026-06-01T00:00:00Z", "pushed_at": "2024-01-01T00:00:00Z", "stargazers_count": 3, "html_url": "https://x/updated"},
	{"name": "empty", "description": "d", "language": null, "created_at": "2026-01-01T00:00:00Z", "updated_at": "2026-07-01T00:00:00Z", "pushed_at": null},
	{"name": "pushed", "description": "d", "topics": ["cli", "v"], "created_at": "2015-01-01T00:00:00Z", "updated_at": "2016-01-01T00:00:00Z", "pushed_at": "2026-05-01T00:00:00Z"},
	{"name": "archived", "description": "d", "archived": true, "updated_at": "2026-01-01T00:00:00Z", "pushed_at": "2019-01-01T00:00:00Z"},
	{"name": "nodesc", "description": null, "pushed_at": "2026-08-01T00:00:00Z"},
	{"name": "private", "description": "d", "private": true, "pushed_at": "2026-08-01T00:00:00Z"},
	{"name": "fork", "description": "d", "fork": true, "pushed_at": "2026-08-01T00:00:00Z"}
]'

fn test_projects_are_sorted_by_last_push() {
	projects := parse_projects(repos, '', 2026)!
	assert projects.map(it.name) == ['pushed', 'updated', 'archived', 'empty']
	assert projects.map(it.status) == ['old', 'active', 'archived', 'active']
	assert projects.map(it.tag) == ['cli', 'v', '', '']
	assert projects[1].stars == 3 && projects[1].year == 2020
	assert projects[1].url == 'https://x/updated'
	assert parse_projects(repos, 'cli', 2026)!.map(it.name) == ['pushed']
}

fn test_the_most_recent_pushes_are_requested() {
	assert projects_url('zed').contains('/users/zed/repos?')
	assert projects_url('zed').contains('sort=pushed&direction=desc')
}

fn test_projects_refuse_another_answer() {
	for body in ['{"message": "rate limit"}', 'oops', ''] {
		parse_projects(body, '', 2026) or {
			assert err.msg().starts_with('the answer is not'), err.msg()
			assert !err.msg().contains('\n'), err.msg()
			continue
		}
		assert false, 'accepted ${body}'
	}
}

fn test_a_failed_request_is_reported() {
	root := os.join_path(os.temp_dir(), 'verne-projects-${os.getpid()}')
	defer {
		os.rmdir_all(root) or {}
	}
	mut site := &Site{
		cfg: config.Config{
			root: root
		}
	}
	// Nothing listens on port 1: the request fails at once.
	url := 'http://127.0.0.1:1/repos'
	site.fetch_projects_at(url, '', {})
	assert site.projects_error.contains('127.0.0.1:1'), site.projects_error
	assert site.warnings.len == 1 && site.warnings[0].contains('is empty'), site.warnings.str()
	site.warnings.clear()
	site.projects_error = ''
	saved := os.join_path(root, '.cache', 'remote', sha256.hexhash(url))
	os.mkdir_all(os.dir(saved))!
	os.write_file(saved, repos)!
	os.utime(saved, 1, 1)!
	site.fetch_projects_at(url, '', {})
	assert site.projects.len == 4 && site.projects_error == ''
	assert site.warnings.len == 1 && site.warnings[0].contains('the last one fetched'), site.warnings.str()

	// A saved answer that is not a list of repositories is refused, not served.
	os.write_file(saved, '{"message": "rate limit"}')!
	site.fetch_projects_at(url, '', {})
	assert site.projects_error.contains('127.0.0.1:1'), site.projects_error
}

// Projects: the public GitHub repositories of `params.githubUser`.
module content

import os
import remote
import time
import x.json2

pub struct Project {
pub:
	name      string
	desc      string
	tag       string // first topic, or lowercased language
	stars     int
	status    string // active | inactive | old | archived, from the last update of any kind
	year      int    // creation year
	pushed_at string // empty when nothing was ever pushed
	url       string
}

fn (mut s Site) fetch_projects() {
	user_v := s.cfg.params['githubUser'] or { return }
	user := user_v.str_or('')
	if user.len == 0 {
		return
	}
	topic := if v := s.cfg.params['projectsTopic'] { v.str_or('') } else { '' }
	mut headers := map[string]string{}
	headers['Accept'] = 'application/vnd.github+json'
	headers['User-Agent'] = 'verne-static-generator'
	if token := os.getenv_opt('GITHUB_TOKEN') {
		if token.len > 0 {
			headers['Authorization'] = 'Bearer ${token}'
		}
	}
	s.fetch_projects_at(projects_url(user), topic, headers)
}

fn projects_url(user string) string {
	return 'https://api.github.com/users/${user}/repos?per_page=100&type=public&sort=pushed&direction=desc'
}

fn (mut s Site) fetch_projects_at(url string, topic string, headers map[string]string) {
	s.load_projects(url, topic, headers) or {
		s.projects_error = err.msg()
		s.warnings << 'the list of GitHub projects is empty: ${err}'
	}
}

fn (mut s Site) load_projects(url string, topic string, headers map[string]string) ! {
	resp := remote.get(url, remote.Options{
		headers:   headers
		cache_dir: os.join_path(s.cfg.root, '.cache', 'remote')
		check:     fn (body string) ! {
			parse_projects(body, '', 0)!
		}
	})!
	s.projects = parse_projects(resp.body, topic, time.now().year)!
	if resp.failure != '' {
		s.warnings << 'the list of GitHub projects is the last one fetched: ${resp.failure}'
	}
	if resp.cache_failure != '' {
		s.warnings << 'the list of GitHub projects could not be saved for the next builds: ${resp.cache_failure}'
	}
}

// parse_projects reads the answer of GitHub, most recent push first. Forks and
// repositories without a description are left out, as are those without `topic`
// when it is set.
fn parse_projects(body string, topic string, this_year int) ![]Project {
	parsed := json2.decode[json2.Any](body) or { return error('the answer is not valid JSON') }
	if parsed !is []json2.Any {
		return error('the answer is not a list of repositories')
	}
	mut out := []Project{}
	for r_any in parsed.as_array() {
		r := r_any.as_map()
		fork := (r['fork'] or { json2.Any(false) }).bool()
		private := (r['private'] or { json2.Any(false) }).bool()
		desc := json_text(r, 'description')
		if fork || private || desc == '' {
			continue
		}
		topics := (r['topics'] or { json2.Any([]json2.Any{}) }).as_array().map(it.str())
		if topic != '' && topic !in topics {
			continue
		}
		year := json_text(r, 'created_at').limit(4).int()
		updated_year := json_text(r, 'updated_at').limit(4).int()
		mut status := 'inactive'
		if (r['archived'] or { json2.Any(false) }).bool() {
			status = 'archived'
		} else if this_year - updated_year > 5 {
			status = 'old'
		} else if updated_year >= this_year - 1 {
			status = 'active'
		}
		out << Project{
			name:      json_text(r, 'name')
			desc:      desc
			tag:       if topics.len > 0 { topics[0] } else { json_text(r, 'language').to_lower() }
			stars:     (r['stargazers_count'] or { json2.Any(0) }).int()
			status:    status
			year:      year
			pushed_at: json_text(r, 'pushed_at')
			url:       json_text(r, 'html_url')
		}
	}
	// An empty date comes last.
	out.sort_with_compare(fn (a &Project, b &Project) int {
		return compare_strings(b.pushed_at, a.pushed_at)
	})
	return out
}

fn json_text(object map[string]json2.Any, key string) string {
	v := object[key] or { return '' }
	return if v is json2.Null { '' } else { v.str() }
}

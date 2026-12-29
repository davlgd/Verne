// Module remote performs build-time HTTP fetches with sane defaults:
//   - http(s) only
//   - 10 s default timeout
//   - 5 MiB default body cap
//   - response cached on disk under `<cache_dir>/<sha256-of-url>`
//
// A cached response is served as is for `cache_ttl_s`. Later on, it only stands in
// for a request that fails, or whose answer cannot be used, so that a site still
// builds offline.
module remote

import os
import net.http
import crypto.sha256
import time

pub struct Options {
pub:
	headers       map[string]string
	timeout_ms    int = 10_000
	max_body_size int = 5 * 1024 * 1024
	cache_dir     string @[required]
	cache_ttl_s   i64 = 3600
	// check refuses a body that the caller cannot use: it is then a failure, and is
	// neither cached nor served.
	check fn (body string) ! @[required]
}

pub struct Response {
pub:
	status_code   int
	body          string
	url           string
	from_cache    bool
	failure       string // why an outdated copy is served, empty otherwise
	cache_failure string // why the answer could not be saved, empty otherwise
}

// get fetches `url` over HTTP(S), or returns the cached response when it is fresh
// or when the request fails.
pub fn get(url string, opts Options) !Response {
	if !(url.starts_with('http://') || url.starts_with('https://')) {
		return error('remote: refusing non-http(s) URL `${url}`')
	}
	cache_path := cache_path_for(url, opts)
	if is_fresh(cache_path, opts.cache_ttl_s) {
		if cached := read_cache(cache_path, opts) {
			return Response{
				status_code: 200
				body:        cached
				url:         url
				from_cache:  true
			}
		}
	}
	resp := fetch(url, opts) or {
		failure := err.msg()
		cached := read_cache(cache_path, opts) or { return error(failure) }
		return Response{
			status_code: 200
			body:        cached
			url:         url
			from_cache:  true
			failure:     failure
		}
	}
	write_cache(cache_path, resp.body) or {
		return Response{
			...resp
			cache_failure: err.msg()
		}
	}
	return resp
}

fn fetch(url string, opts Options) !Response {
	mut req := http.new_request(.get, url, '')
	for k, v in opts.headers {
		req.add_custom_header(k, v) or {}
	}
	req.read_timeout = i64(opts.timeout_ms) * time.millisecond
	req.write_timeout = i64(opts.timeout_ms) * time.millisecond
	resp := req.do() or { return error('remote: ${url}: ${err}') }
	if resp.status_code < 200 || resp.status_code >= 300 {
		return error('remote: ${url}: HTTP ${resp.status_code}')
	}
	if resp.body.len > opts.max_body_size {
		return error('remote: ${url}: body exceeds ${opts.max_body_size} bytes')
	}
	opts.check(resp.body) or { return error('remote: ${url}: ${err}') }
	return Response{
		status_code: resp.status_code
		body:        resp.body
		url:         url
	}
}

fn cache_path_for(url string, opts Options) string {
	hash := sha256.hexhash(url)
	return os.join_path(opts.cache_dir, hash)
}

// is_fresh tells whether the cached response is recent enough to skip the request.
// One dated in the future, saved while the clock was wrong, is not.
fn is_fresh(path string, ttl_s i64) bool {
	stat := os.stat(path) or { return false }
	age := time.now().unix() - i64(stat.mtime)
	return age >= 0 && age < ttl_s
}

// read_cache returns the cached response if it can be used, whatever its age.
fn read_cache(path string, opts Options) ?string {
	body := os.read_file(path) or { return none }
	opts.check(body) or { return none }
	return body
}

// remove_old_drafts deletes what builds interrupted in write_cache left behind.
fn remove_old_drafts(path string) {
	dir := os.dir(path)
	for name in os.ls(dir) or { return } {
		draft := os.join_path(dir, name)
		if name.starts_with(os.file_name(path) + '-')
			&& time.now().unix() - os.file_last_mod_unix(draft) > 3600 {
			os.rm(draft) or {}
		}
	}
}

fn write_cache(path string, body string) ! {
	os.mkdir_all(os.dir(path))!
	remove_old_drafts(path)
	// The previous copy is the fallback: it stays until the new one is complete.
	// Renaming also replaces a link that a site ships here, instead of writing to
	// the file it leads to.
	draft := '${path}-${os.getpid()}-${time.now().unix_nano()}'
	defer {
		os.rm(draft) or {}
	}
	os.write_file(draft, body)!
	// A full disk may only show when the file is closed.
	if os.file_size(draft) != u64(body.len) {
		return error('incomplete write to ${draft}')
	}
	os.rename(draft, path)!
}

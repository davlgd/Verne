module remote

import net
import os
import time

// Nothing listens on port 1: the request fails at once.
const url = 'http://127.0.0.1:1/repos'

fn options() Options {
	return Options{
		cache_dir: os.join_path(os.temp_dir(), 'verne-remote-${os.getpid()}')
		check:     fn (body string) ! {
			if !body.starts_with('[') {
				return error('not a list')
			}
		}
	}
}

fn testsuite_end() {
	os.rmdir_all(options().cache_dir) or {}
}

fn test_refuses_non_http_scheme() {
	get('file:///etc/passwd', options()) or {
		assert err.msg().contains('refusing')
		return
	}
	assert false, 'expected error for file:// URL'
}

fn test_a_failed_request_falls_back_on_the_cache() {
	opts := options()
	if _ := get(url, opts) {
		assert false, 'expected an error without a cached response'
	}
	path := cache_path_for(url, opts)
	write_cache(path, '[saved]')!
	fresh := get(url, opts)!
	assert fresh.body == '[saved]' && fresh.failure == ''

	os.utime(path, 1, 1)!
	stale := get(url, opts)!
	assert stale.body == '[saved]' && stale.from_cache
	assert stale.failure.contains('127.0.0.1:1'), stale.failure

	// Saved while the clock was a day ahead.
	tomorrow := int(time.now().unix()) + 86_400
	os.utime(path, tomorrow, tomorrow)!
	assert get(url, opts)!.failure != ''
}

fn test_the_cache_is_replaced_and_never_written_through_a_link() {
	$if windows {
		return
	}
	dir := os.join_path(options().cache_dir, 'link')
	os.mkdir_all(dir)!
	outside := os.join_path(dir, 'outside')
	entry := os.join_path(dir, 'entry')
	os.write_file(outside, 'mine')!
	os.symlink(outside, entry)!
	recent, old := entry + '-1-1', entry + '-1-2'
	for draft in [recent, old] {
		os.write_file(draft, '[')!
	}
	os.utime(old, 1, 1)!
	write_cache(entry, '[new]')!
	assert os.exists(recent) && !os.exists(old), 'only old drafts are removed'
	os.rm(recent)!
	assert os.read_file(outside)! == 'mine'
	assert os.read_file(entry)! == '[new]' && !os.is_link(entry)
	assert os.ls(dir)!.len == 2, 'the draft is still there'
}

// serve answers one request with each of `answers`, then stops. It returns the
// requests that it received.
fn serve(mut listener net.TcpListener, answers []string) []string {
	mut requests := []string{}
	for answer in answers {
		mut conn := listener.accept() or { panic(err) }
		mut buf := []u8{len: 4096}
		n := conn.read(mut buf) or { panic(err) }
		requests << buf[..n].bytestr()
		status, body := answer.split_once(' ') or { panic(answer) }
		conn.write_string('HTTP/1.1 ${status} X\r\nContent-Length: ${body.len}\r\nConnection: close\r\n\r\n${body}') or {
			panic(err)
		}
		conn.close() or {}
	}
	return requests
}

fn test_only_a_usable_answer_replaces_the_cache() {
	mut listener := net.listen_tcp(.ip, '127.0.0.1:0')!
	defer {
		listener.close() or {}
	}
	local := 'http://127.0.0.1:${listener.addr()!.port()!}/repos'
	server := spawn serve(mut listener, ['200 [first]', '500 [error]', '200 <html>login</html>',
		'200 [second]', '200 [third]'])
	opts := Options{
		...options()
		headers: {
			'Accept': 'application/test'
		}
	}
	path := cache_path_for(local, opts)
	for i, want in ['[first]', '[first]', '[first]', '[second]'] {
		resp := get(local, opts)!
		assert resp.body == want, 'request ${i}'
		assert (resp.failure != '') == (i in [1, 2]), resp.failure
		assert resp.cache_failure == ''
		assert os.read_file(path)! == want, 'cache after request ${i}'
		os.utime(path, 1, 1)!
	}
	// A file stands where the cache directory should be.
	blocked := os.join_path(opts.cache_dir, 'file')
	os.write_file(blocked, '')!
	unsaved := get(local, Options{ ...opts, cache_dir: blocked })!
	assert unsaved.body == '[third]' && unsaved.cache_failure != ''
	requests := server.wait()
	assert requests[0].contains('Accept: application/test')

	// A cached answer that cannot be used is not served, even when it is fresh.
	os.write_file(path, '<html>')!
	listener.close()!
	if resp := get(local, opts) {
		assert false, 'served ${resp.body}'
	}
}

// Verne — minimal static site generator written in V.
//
// Two real subcommands: `build` and `server`. Everything else (`version`,
// `help`) is a one-liner.
module main

import os
import time
import config
import content
import highlight
import meta
import render
import net
import net.http
import net.urllib
import hash.fnv1a
import sync.stdatomic

fn main() {
	args := os.args[1..]
	if args.len == 0 {
		print_usage()
		exit(2)
	}
	cmd := args[0]
	rest := args[1..]
	topic := if cmd == 'serve' { 'server' } else { cmd }
	if _ := find_command(topic) {
		// Intercept `--help`/`-h` after a known subcommand so `verne build --help`
		// prints the topic-specific help instead of erroring as an unknown flag.
		if rest.len > 0 && rest[0] in ['--help', '-h'] {
			print_help(topic)
			return
		}
		run_command(topic, rest) or { fail(err) }
		return
	}
	match cmd {
		'version' {
			println('verne ${meta.version}')
		}
		'--version', '-v' {
			eprintln('verne: `${cmd}` is not a flag — did you mean `verne version`?')
			exit(2)
		}
		'help', '--help', '-h' {
			asked := if rest.len > 0 { rest[0] } else { '' }
			wanted := if asked == 'serve' { 'server' } else { asked }
			if wanted != '' {
				find_command(wanted) or {
					eprintln('verne: unknown help topic `${asked}` (expected ${command_names()})')
					exit(2)
				}
			}
			print_help(wanted)
		}
		else {
			eprintln('verne: unknown command `${cmd}` — try `verne help`')
			exit(2)
		}
	}
}

// run_command dispatches a documented subcommand to its handler. The name
// must come from the `commands` table (`serve` already normalised to
// `server`); anything else is a programming error.
fn run_command(name string, args []string) ! {
	match name {
		'init' { cmd_init(args)! }
		'build' { cmd_build(args)! }
		'server' { cmd_server(args)! }
		'clean' { cmd_clean(args)! }
		else {
			return error('verne: no handler for `${name}`')
		}
	}
}

// Command is one row of the CLI reference: the synopsis printed by
// `verne help`, the paragraph printed by `verne help <name>`, and the
// flags that subcommand accepts. Both pages read the same table, so a
// one-line summary can never drift from what the command actually does.
struct Command {
	name           string
	args           string
	summary        string
	about          string
	flags          []string
	accepts_common bool // DIR / -r / -c, printed once as "Common flags"
}

const common_flags = [
	'  DIR                   project root (defaults to current directory)',
	'  -r, --root DIR        same as positional DIR',
	'  -c, --config FILE     load a specific config file instead of <DIR>/verne.yaml',
	'                        (mutually exclusive with DIR/-r)',
]!

const commands = [
	Command{
		name:    'init'
		args:    '[DIR] [flags]'
		summary: 'scaffold a new site (interactive on a TTY)'
		about:   'Scaffolds a site in DIR (the current directory when omitted): verne.yaml,
a starter content/ tree, static/, and — unless --theme names a theme you
provide yourself — a minimal theme under themes/. On a TTY it prompts for
title, base URL, locale and tagline; -y takes the defaults instead.
Existing files are left alone; only --force rewrites verne.yaml.'
		flags:   [
			'  DIR                   directory to scaffold (defaults to current directory)',
			'  --title T             site title',
			'  --theme N             bundle a starter theme named N (default: scaffold one)',
			'  -u, --base-url URL    site base URL',
			'  -l, --locale L        content locale (e.g. en-us)',
			'  --tagline T           short tagline shown on the home page',
			'  -y, --yes             accept all defaults — skip the interactive prompts',
			'  -f, --force           scaffold into a non-empty directory (overwrites verne.yaml)',
		]
	},
	Command{
		name:           'build'
		args:           '[DIR] [flags]'
		summary:        'render the site into <DIR>/public/'
		about:          'Renders the pages under content/ into <DIR>/public/, together with the
fingerprinted CSS/JS bundles, the static/ files, 404.html, the sitemap,
the RSS feed and the llms.txt outputs. The output directory is wiped
first, so a renamed page leaves nothing stale behind. Needs `chroma` on
PATH for code highlighting.'
		accepts_common: true
		flags:          [
			'  -u, --base-url URL    override the baseURL from verne.yaml',
			'  -o, --output-dir DIR  override the output directory (defaults to <DIR>/public)',
			'  -D, --drafts          include drafts and the pages held back until their date',
		]
	},
	Command{
		name:           'server'
		args:           '[DIR] [flags]'
		summary:        'render the site, then watch and serve it (default :1313)'
		about:          'Runs the same build as `verne build`, then serves the output directory
on 127.0.0.1:1313 (or -p PORT) over plain HTTP until you stop it with
Ctrl-C. It also watches verne.yaml and the content/, themes/ and static/
trees: a saved edit rebuilds the site and reloads the open page. Pass
--no-watch to serve the build as-is instead.'
		accepts_common: true
		flags:          [
			'  -u, --base-url URL    override the baseURL from verne.yaml',
			'  -o, --output-dir DIR  override the output directory (defaults to <DIR>/public)',
			'  -D, --drafts          include drafts and the pages held back until their date',
			'  -p, --port N          listen port (default 1313)',
			'  --open                open the served URL in the default browser',
			'  --no-watch            serve the build as-is: no rebuild, no live reload',
		]
	},
	Command{
		name:           'clean'
		args:           '[DIR] [flags]'
		summary:        'remove the build output'
		about:          'Removes the build output — <DIR>/public, or the directory given to
-o — and, with --all, every cache under <DIR>/.cache/. Refuses any
path that sits outside the project root or that looks like a source tree
(one holding content/, themes/, .git/ or verne.yaml).'
		accepts_common: true
		flags:          [
			'  -o, --output-dir DIR  remove this directory instead of <DIR>/public',
			'  --all                 also remove caches under <DIR>/.cache/',
		]
	},
]!

fn print_usage() {
	print_help('')
}

// command_names lists the documented subcommands for error messages, e.g.
// `init, build, server, or clean`.
fn command_names() string {
	names := []string{len: commands.len, init: commands[index].name}
	return names[..names.len - 1].join(', ') + ', or ' + names.last()
}

// find_command returns the table row for a subcommand name, or none when the
// name is not a documented subcommand.
fn find_command(name string) ?Command {
	for c in commands {
		if c.name == name {
			return c
		}
	}
	return none
}

// print_help renders the usage, optionally focused on one subcommand. With an
// empty topic it prints the full reference (default `verne` and `verne help`
// behaviour); with a subcommand name it prints what that command does plus
// only the flags it accepts, so `verne help build` and `verne build --help`
// give a short, on-topic page.
fn print_help(topic string) {
	println('verne ${meta.version} — minimal static site generator')
	println('')
	if cmd := find_command(topic) {
		println('Usage:')
		println('  verne ${cmd.name} ${cmd.args}')
		println('')
		println(cmd.about)
		println('')
		if cmd.accepts_common {
			println('Common flags:')
			for line in common_flags {
				println(line)
			}
			println('')
		}
		println('${cmd.name} flags:')
		for line in cmd.flags {
			println(line)
		}
		return
	}
	println('Usage:')
	for c in commands {
		println('  verne ${c.name:-6} ${c.args:-15} ${c.summary}')
	}
	println('  verne version                print the version')
	println('  verne help [SUBCOMMAND]      print full or per-subcommand help')
	println('')
	println('Common flags (build, server, clean):')
	for line in common_flags {
		println(line)
	}
	for c in commands {
		println('')
		println('${c.name} flags:')
		for line in c.flags {
			println(line)
		}
	}
	println('')
	println('Run `verne help SUBCOMMAND` (or `verne SUBCOMMAND --help`) for what a')
	println('subcommand does and the flags it takes.')
}

// load_cfg resolves a project root or explicit config file from CLI args.
// Returns the loaded config plus the index after the consumed args.
fn load_cfg(dir string, config_file string) !config.Config {
	if config_file != '' {
		return config.load_file(config_file)!
	}
	root := if dir != '' { os.real_path(dir) } else { os.getwd() }
	if !os.is_dir(root) {
		return error('not a directory: `${root}`')
	}
	return config.load(root)!
}

fn fail(err IError) {
	eprintln('verne: ${err}')
	exit(1)
}

// parse_port accepts a decimal port number in 1..65535. Rejects empty
// strings, leading signs, embedded non-digits, and leading whitespace —
// `string.int()` alone would silently coerce `+80`/`80abc`/` 80` to a
// number and let an invalid value reach `net.listen_tcp`.
fn parse_port(raw string) !int {
	if raw == '' {
		return error('empty')
	}
	for c in raw {
		if c < `0` || c > `9` {
			return error('non-digit `${c.ascii_str()}`')
		}
	}
	n := raw.int()
	if n < 1 || n > 65535 {
		return error('out of range')
	}
	return n
}

// resolve_output_dir normalises a CLI -o value: absolute paths pass through,
// relative paths resolve against the project root (not cwd) so
// `verne build /path/to/site -o out` writes under the site, not next to the
// shell's working directory. Uses `os.norm_path` (syntactic) rather than
// `os.real_path` (filesystem-walking) because the target directory typically
// does not exist yet at this point — `real_path` would leave `..` segments
// in place and let an output-dir slip past the project-root bounds check.
fn resolve_output_dir(raw string, root string) string {
	joined := if os.is_abs_path(raw) { raw } else { os.join_path(root, raw) }
	return os.norm_path(joined)
}

fn cmd_build(args []string) ! {
	mut dir := ''
	mut config_file := ''
	mut base_url := ''
	mut output_dir := ''
	mut drafts := false
	mut i := 0
	for i < args.len {
		a := args[i]
		match a {
			'-c', '--config' {
				i++
				if i >= args.len {
					return error('build: ${a} requires a value')
				}
				config_file = args[i]
			}
			'-r', '--root' {
				i++
				if i >= args.len {
					return error('build: ${a} requires a value')
				}
				if dir != '' {
					return error('build: ${a} conflicts with positional DIR')
				}
				dir = args[i]
			}
			'-u', '--base-url' {
				i++
				if i >= args.len {
					return error('build: ${a} requires a value')
				}
				base_url = args[i]
			}
			'-o', '--output-dir' {
				i++
				if i >= args.len {
					return error('build: ${a} requires a value')
				}
				output_dir = args[i]
			}
			'-D', '--drafts' {
				drafts = true
			}
			else {
				if a.starts_with('-') {
					return error('build: unknown flag `${a}`')
				}
				if dir != '' {
					return error('build: unexpected argument `${a}`')
				}
				dir = a
			}
		}

		i++
	}
	if config_file != '' && dir != '' {
		return error('build: -c/--config and DIR/-r are mutually exclusive (the config file pins its own root)')
	}
	highlight.ensure_available()!
	mut cfg := load_cfg(dir, config_file)!
	cfg.include_drafts = drafts
	if base_url != '' {
		cfg.base_url = config.clean_base_url(base_url)!
	}
	if output_dir != '' {
		cfg.output_dir = resolve_output_dir(output_dir, cfg.root)
	}
	if cfg.output_dir == '' {
		cfg.output_dir = os.join_path(cfg.root, 'public')
	}
	render.assert_output_under_root(cfg.output_dir, cfg.root)!
	println(build_once(cfg)!)
}

fn cmd_init(args []string) ! {
	mut dir := ''
	mut title := ''
	mut theme := ''
	mut base_url := ''
	mut locale := ''
	mut tagline := ''
	mut force := false
	mut yes := false
	mut i := 0
	for i < args.len {
		a := args[i]
		match a {
			'--title' {
				i++
				if i >= args.len {
					return error('init: ${a} requires a value')
				}
				title = args[i]
			}
			'--theme' {
				i++
				if i >= args.len {
					return error('init: ${a} requires a value')
				}
				theme = args[i]
			}
			'--base-url', '-u' {
				i++
				if i >= args.len {
					return error('init: ${a} requires a value')
				}
				base_url = args[i]
			}
			'--locale', '-l' {
				i++
				if i >= args.len {
					return error('init: ${a} requires a value')
				}
				locale = args[i]
			}
			'--tagline' {
				i++
				if i >= args.len {
					return error('init: ${a} requires a value')
				}
				tagline = args[i]
			}
			'--force', '-f' {
				force = true
			}
			'--yes', '-y' {
				yes = true
			}
			else {
				if a.starts_with('-') {
					return error('init: unknown flag `${a}`')
				}
				if dir != '' {
					return error('init: unexpected argument `${a}`')
				}
				dir = a
			}
		}

		i++
	}
	target := if dir == '' { os.getwd() } else { os.real_path(dir) }
	if os.exists(target) {
		if !os.is_dir(target) {
			return error('init: ${target} exists and is not a directory')
		}
		entries := os.ls(target) or { []string{} }
		visible := entries.filter(!it.starts_with('.'))
		if visible.len > 0 && !force {
			return error('init: ${target} is not empty (use --force to scaffold anyway)')
		}
	} else {
		os.mkdir_all(target) or { return error('init: cannot create ${target} (${err})') }
	}
	// Mirror mdBook / Zola: when stdin is a TTY and no `--yes` was passed,
	// prompt for the bits that are tedious to retype later. Anything already
	// supplied via flags skips its prompt — that keeps the command scriptable.
	interactive := !yes && os.is_atty(0) > 0
	if interactive {
		if title == '' {
			title = prompt_with_default('Site title', 'My Verne site')
		}
		if base_url == '' {
			base_url = prompt_with_default('Base URL', 'http://localhost:1313/')
		}
		if locale == '' {
			locale = prompt_with_default('Locale', 'en')
		}
		if tagline == '' {
			tagline = prompt_with_default('Tagline (optional, blank to skip)', '')
		}
		if theme == '' {
			ans := prompt_with_default('Bundle the default theme? (Y/n)', 'Y')
			if ans.to_lower().starts_with('n') {
				theme = prompt_with_default('Theme name (will be referenced from verne.yaml; you provide the files)', 'custom')
			}
		}
	}
	if title == '' {
		title = 'My Verne site'
	}
	if base_url == '' {
		base_url = 'http://localhost:1313/'
	}
	if locale == '' {
		locale = 'en'
	}
	// `--theme X` opts out of the bundled default — the user is bringing
	// their own theme. We still create the parent `themes/` dir and write
	// the chosen name into verne.yaml, but we don't scaffold any files
	// inside `themes/X/`.
	theme_name := if theme != '' { theme } else { 'default' }
	scaffold_default_theme := theme == ''
	theme_dir := os.join_path(target, 'themes', theme_name)
	mut subs := ['content/posts', 'static', 'themes']
	if scaffold_default_theme {
		subs << os.join_path('themes', theme_name, 'templates/_default')
		subs << os.join_path('themes', theme_name, 'templates/partials')
		subs << os.join_path('themes', theme_name, 'assets/css')
		subs << os.join_path('themes', theme_name, 'assets/js')
	}
	for sub in subs {
		os.mkdir_all(os.join_path(target, sub)) or { return error('init: ${err}') }
	}
	cfg_path := os.join_path(target, 'verne.yaml')
	if !os.exists(cfg_path) || force {
		if os.exists(cfg_path) {
			eprintln('init: overwriting verne.yaml (--force); existing content/, themes/, and other files left untouched')
		}
		os.write_file(cfg_path, scaffold_config(title, theme_name, base_url, locale, tagline)) or {
			return error('init: cannot write verne.yaml (${err})')
		}
	}
	gi_path := os.join_path(target, '.gitignore')
	if !os.exists(gi_path) {
		os.write_file(gi_path, '/public/\n/.cache/\n') or {
			return error('init: cannot write .gitignore (${err})')
		}
	}
	for rel, body in scaffold_content_files() {
		full := os.join_path(target, rel)
		os.mkdir_all(os.dir(full)) or { return error('init: ${err}') }
		if !os.exists(full) {
			os.write_file(full, body) or { return error('init: cannot write ${rel} (${err})') }
		}
	}
	if scaffold_default_theme {
		// Only scaffold the theme files when the directory is fresh — never
		// stomp on a user's customised theme on a re-run with --force.
		for path, body in scaffold_theme_files() {
			full := os.join_path(theme_dir, path)
			if !os.exists(full) {
				os.write_file(full, body) or { return error('init: cannot write ${path} (${err})') }
			}
		}
	}
	in_cwd := target == os.getwd()
	println('Scaffolded Verne site in ${target}')
	if scaffold_default_theme {
		if in_cwd {
			println('Next: verne server')
		} else {
			println('Next: cd ${target} && verne server')
		}
	} else {
		theme_path := os.join_path(target, 'themes', theme_name)
		build_arg := if in_cwd { '' } else { ' ${target}' }
		println('Next: drop your `${theme_name}` theme into ${theme_path}/ and run `verne build${build_arg}`')
	}
}

fn prompt_with_default(prompt string, default_value string) string {
	suffix := if default_value == '' { '' } else { ' [${default_value}]' }
	print('${prompt}${suffix}: ')
	os.flush()
	answer := os.get_line().trim_space()
	if answer == '' {
		return default_value
	}
	return answer
}

fn cmd_clean(args []string) ! {
	mut dir := ''
	mut config_file := ''
	mut output_dir := ''
	mut clean_cache := false
	mut i := 0
	for i < args.len {
		a := args[i]
		match a {
			'-c', '--config' {
				i++
				if i >= args.len {
					return error('clean: ${a} requires a value')
				}
				config_file = args[i]
			}
			'-r', '--root' {
				i++
				if i >= args.len {
					return error('clean: ${a} requires a value')
				}
				if dir != '' {
					return error('clean: ${a} conflicts with positional DIR')
				}
				dir = args[i]
			}
			'-o', '--output-dir' {
				i++
				if i >= args.len {
					return error('clean: ${a} requires a value')
				}
				output_dir = args[i]
			}
			'--all' {
				clean_cache = true
			}
			else {
				if a.starts_with('-') {
					return error('clean: unknown flag `${a}`')
				}
				if dir != '' {
					return error('clean: unexpected argument `${a}`')
				}
				dir = a
			}
		}

		i++
	}
	if config_file != '' && dir != '' {
		return error('clean: -c/--config and DIR/-r are mutually exclusive (the config file pins its own root)')
	}
	mut cfg := load_cfg(dir, config_file)!
	if output_dir != '' {
		cfg.output_dir = resolve_output_dir(output_dir, cfg.root)
	}
	out := if cfg.output_dir != '' { cfg.output_dir } else { os.join_path(cfg.root, 'public') }
	mut removed := []string{}
	if os.exists(out) {
		render.ensure_safe_to_wipe(out, cfg.root)!
		os.rmdir_all(out) or { return error('cannot remove ${out}: ${err}') }
		removed << os.real_path(out)
	}
	if clean_cache {
		cache := os.join_path(cfg.root, '.cache')
		if os.exists(cache) {
			os.rmdir_all(cache) or { return error('cannot remove ${cache}: ${err}') }
			removed << cache
		}
	}
	if removed.len == 0 {
		println('Nothing to clean.')
	} else {
		for p in removed {
			println('Removed ${p}')
		}
	}
}

fn cmd_server(args []string) ! {
	opts := parse_server_args(args)!
	cfg := resolve_server_cfg(opts)!
	highlight.ensure_available()!
	println(build_once(cfg)!)
	addr := '127.0.0.1:${opts.port}'
	listener := net.listen_tcp(.ip, addr) or {
		return error('server: cannot bind ${addr} (${err.msg()}) — is port ${opts.port} already in use?')
	}
	url := 'http://${addr}/'
	println('Serving ${cfg.output_dir} on ${url}')
	// The reload counter is shared with the watcher thread. With --no-watch
	// the handler never gets one and serves the output byte-for-byte.
	mut handler := FileHandler{
		root: cfg.output_dir
	}
	if !opts.no_watch {
		live := &LiveReload{}
		spawn watch_loop(opts, cfg, os.executable(), live)
		handler = FileHandler{
			root: cfg.output_dir
			live: live
		}
		println('Watching for changes — saved edits rebuild and reload the page')
	}
	if opts.open_browser {
		// Some openers only return once the browser is closed.
		spawn open_url(url)
	}
	mut server := &http.Server{
		addr:                 addr
		listener:             listener
		show_startup_message: false
		handler:              handler
	}
	server.listen_and_serve()
}

// parse_server_args reads the command line of `verne server`.
fn parse_server_args(args []string) !ServerOptions {
	mut opts := ServerOptions{}
	mut i := 0
	for i < args.len {
		a := args[i]
		match a {
			'-p', '--port' {
				i++
				if i >= args.len {
					return error('server: ${a} requires a value')
				}
				raw := args[i]
				opts.port = parse_port(raw) or {
					return error('server: ${a} expects a port number 1..65535, got `${raw}`')
				}
			}
			'--open' {
				opts.open_browser = true
			}
			'--no-watch' {
				opts.no_watch = true
			}
			'-c', '--config' {
				i++
				if i >= args.len {
					return error('server: ${a} requires a value')
				}
				opts.config_file = args[i]
			}
			'-r', '--root' {
				i++
				if i >= args.len {
					return error('server: ${a} requires a value')
				}
				if opts.dir != '' {
					return error('server: ${a} conflicts with positional DIR')
				}
				opts.dir = args[i]
			}
			'-u', '--base-url' {
				i++
				if i >= args.len {
					return error('server: ${a} requires a value')
				}
				opts.base_url = args[i]
			}
			'-o', '--output-dir' {
				i++
				if i >= args.len {
					return error('server: ${a} requires a value')
				}
				opts.output_dir = args[i]
			}
			'-D', '--drafts' {
				opts.drafts = true
			}
			else {
				if a.starts_with('-') {
					return error('server: unknown flag `${a}`')
				}
				if opts.dir != '' {
					return error('server: unexpected argument `${a}`')
				}
				opts.dir = a
			}
		}

		i++
	}
	if opts.config_file != '' && opts.dir != '' {
		return error('server: -c/--config and DIR/-r are mutually exclusive (the config file pins its own root)')
	}
	return opts
}

// ServerOptions is what `verne server` read from the command line. The
// watcher keeps it so every rebuild gets the same command line and re-reads
// the config — editing verne.yaml is a source change like any other.
struct ServerOptions {
mut:
	dir          string
	config_file  string
	base_url     string
	output_dir   string
	drafts       bool
	port         int = 1313
	open_browser bool
	no_watch     bool
}

// resolve_server_cfg loads the config for a `verne server` run and applies
// the CLI overrides. `output_dir` comes back resolved, never empty, so the
// caller does not have to re-derive the default.
fn resolve_server_cfg(opts ServerOptions) !config.Config {
	mut cfg := load_cfg(opts.dir, opts.config_file)!
	cfg.include_drafts = opts.drafts
	if opts.base_url != '' {
		cfg.base_url = config.clean_base_url(opts.base_url)!
	}
	if opts.output_dir != '' {
		cfg.output_dir = resolve_output_dir(opts.output_dir, cfg.root)
	}
	if cfg.output_dir == '' {
		cfg.output_dir = os.join_path(cfg.root, 'public')
	}
	render.assert_output_under_root(cfg.output_dir, cfg.root)!
	return cfg
}

const warning_prefix = 'verne: warning: '

// load_site hands each warning to `warn`.
fn load_site(cfg config.Config, warn fn (string)) !&content.Site {
	// Before the build: a misspelt key is often what makes it fail.
	for warning in cfg.warnings {
		warn(warning)
	}
	if warning := cfg.base_url_warning() {
		warn(warning)
	}
	site := content.build_site(cfg)!
	for warning in site.warnings {
		warn(warning)
	}
	return site
}

fn print_warning(warning string) {
	eprintln(warning_line(warning))
}

// warning_line puts a warning on one line: split_output knows it by its start.
fn warning_line(warning string) string {
	return warning_prefix + warning.split_into_lines().map(it.trim_space()).join(' ')
}

// build_once renders the whole site and returns a report of what it did.
fn build_once(cfg config.Config) !string {
	t_start := time.now()
	site := load_site(cfg, print_warning)!
	mut renderer := render.new(cfg, site)!
	count := renderer.build()!
	dur := time.now() - t_start
	report := 'Built ${count} pages in ${dur.milliseconds()}ms → ${os.real_path(cfg.output_dir)}/'
	note := left_out_note(site.drafts, site.scheduled) or { return report }
	return report + '\n' + note
}

const left_out_prefix = 'Left out '

// left_out_note tells how many pages the build did not publish, if any.
fn left_out_note(drafts int, scheduled int) ?string {
	mut parts := []string{}
	if drafts > 0 {
		parts << '${drafts} marked `draft: true`'
	}
	if scheduled > 0 {
		parts << '${scheduled} dated in the future'
	}
	if parts.len == 0 {
		return none
	}
	return left_out_prefix + parts.join(' and ') + ' (--drafts includes them)'
}

// build_args is the `verne build` command line that renders the site `opts`
// describes into `out`.
fn build_args(opts ServerOptions, out string) []string {
	mut args := ['build', '-o', out]
	if opts.config_file != '' {
		args << ['-c', opts.config_file]
	} else if opts.dir != '' {
		args << ['-r', opts.dir]
	}
	if opts.base_url != '' {
		args << ['-u', opts.base_url]
	}
	if opts.drafts {
		args << '--drafts'
	}
	return args
}

// rebuild has `exe` (this verne binary) render into a staging directory and
// swaps it in only once the render succeeded. A build wipes its output before
// it renders, so building straight into the served directory would leave a
// typo in a template serving 404s until it is fixed.
//
// The render runs in a process of its own because V never frees a closure or
// what it captures, and the template objects are closures over the whole page
// graph: rebuilding in place would keep every past version of the site in
// memory until the server slows down and aborts.
//
// Returns the note of the build on the pages it left out, or ''.
fn rebuild(exe string, opts ServerOptions, cfg config.Config) !string {
	staging := os.join_path(cfg.root, '.cache', 'rebuild')
	previous := os.join_path(cfg.root, '.cache', 'previous')
	if !os.is_executable(exe) {
		return error('the verne binary is no longer at ${exe} — restart the server')
	}
	mut cmd := [exe]
	cmd << build_args(opts, staging)
	res := os.exec(cmd)
	warnings, reason := split_output(res.output)
	for warning in warnings {
		eprintln(warning)
	}
	if res.exit_code != 0 {
		return error(if reason != '' {
			reason
		} else {
			'the build exited with code ${res.exit_code}'
		})
	}
	// Swap by renaming twice rather than deleting first: the served
	// directory is only absent between the two renames, and if the second
	// one fails the last good build goes straight back.
	os.rmdir_all(previous) or {}
	served := os.exists(cfg.output_dir)
	if served {
		// The staged build wiped the staging directory, not this one, so the
		// guard a build normally applies has to be repeated here.
		render.ensure_safe_to_wipe(cfg.output_dir, cfg.root)!
		os.mv(cfg.output_dir, previous) or {
			return error('cannot move ${cfg.output_dir} aside: ${err}')
		}
	}
	os.mv(staging, cfg.output_dir) or {
		if served {
			os.mv(previous, cfg.output_dir) or {
				return error('cannot install ${staging} (${err}), and the previous build is stranded in ${previous}')
			}
		}
		return error('cannot move ${staging} to ${cfg.output_dir}: ${err}')
	}
	os.rmdir_all(previous) or {}
	return res.output.split_into_lines().filter(it.starts_with(left_out_prefix)).join('\n')
}

// split_output separates the warnings of a build from the rest of what it printed,
// which is the reason of the failure when it failed.
fn split_output(output string) ([]string, string) {
	lines := output.split_into_lines()
	rest := lines.filter(!it.starts_with(warning_prefix)).join('\n')
	return lines.filter(it.starts_with(warning_prefix)), rest.trim_space().trim_string_left('verne: ')
}

// watch_loop rebuilds the site whenever a watched source file changes, then
// bumps the reload generation so connected browsers refresh. A failed
// rebuild is reported and the loop carries on: a typo in a template must
// not take the dev server down.
fn watch_loop(opts ServerOptions, cfg config.Config, exe string, live &LiveReload) {
	roots := watch_roots(cfg)
	mut last := tree_fingerprint(roots, cfg.output_dir)
	for {
		time.sleep(watch_interval)
		mut fp := tree_fingerprint(roots, cfg.output_dir)
		if fp == last {
			continue
		}
		// A "save all" or a `git checkout` touches many files; wait for the
		// tree to stop moving so a burst costs one rebuild, not one each.
		for {
			time.sleep(watch_debounce)
			settled := tree_fingerprint(roots, cfg.output_dir)
			if settled == fp {
				break
			}
			fp = settled
		}
		last = fp
		t_start := time.now()
		// The listener, the fingerprint's skip path and the directory the
		// handler reads were bound to the output resolved at startup, so the
		// swap has to target that one; the build itself only sees staging.
		note := rebuild(exe, opts, cfg) or {
			eprintln('verne: rebuild failed, still serving the last good build: ${err}')
			continue
		}
		dur := time.now() - t_start
		println('Rebuilt in ${dur.milliseconds()}ms')
		if note != '' {
			println(note)
		}
		live.bump()
	}
}

// watch_roots lists what a build reads: the config file itself plus the
// content, theme, and static trees under the project root.
fn watch_roots(cfg config.Config) []string {
	mut roots := []string{}
	if cfg.source_path != '' {
		roots << cfg.source_path
	}
	for name in ['content', 'themes', 'static'] {
		roots << os.join_path(cfg.root, name)
	}
	return roots
}

// tree_fingerprint sums a (path, mtime, size) hash over every watched file.
// Any difference means "something changed" — no timestamp comparison, so a
// checkout that moves files backwards in time still triggers a rebuild.
// mtime has one-second resolution, so two edits to the same file inside the
// same second are only caught when the size changes.
fn tree_fingerprint(roots []string, skip string) u64 {
	mut sum := u64(0)
	for root in roots {
		sum += path_fingerprint(root, skip, 0)
	}
	return sum
}

fn path_fingerprint(path string, skip string, depth int) u64 {
	if depth > watch_max_depth || path == skip {
		return 0
	}
	if os.is_dir(path) {
		// Themes may be symlinked (themes/_shared), so the walk follows
		// links and the depth limit is what keeps a loop finite. A path we
		// cannot read contributes nothing: a missing content/ or static/ is
		// normal, and an unreadable one is the build's problem to report.
		entries := os.ls(path) or { return 0 }
		mut sum := u64(0)
		for name in entries {
			if name.starts_with('.') {
				continue
			}
			sum += path_fingerprint(os.join_path(path, name), skip, depth + 1)
		}
		return sum
	}
	st := os.stat(path) or { return 0 }
	// The path goes into the hash so a rename registers even when the
	// content, and therefore mtime and size, carry over unchanged.
	return fnv1a.sum64_string(path) ^ (u64(st.mtime) * 31 + st.size)
}

// LiveReload is the rebuild counter shared between the watcher thread and
// the HTTP handlers. Browsers poll `/__verne/reload`; when the number they
// get back differs from the one the page loaded with, they refresh.
@[heap]
struct LiveReload {
mut:
	generation u64
}

fn (lr &LiveReload) current() u64 {
	return stdatomic.load_u64(&lr.generation)
}

fn (lr &LiveReload) bump() {
	stdatomic.add_u64(&lr.generation, 1)
}

// open_url asks the OS to open `url` in the user's default browser.
// Best-effort: the spawned helper's exit code is ignored — the server still
// runs even if no opener is installed (e.g. headless Linux without xdg-open).
// `url` is passed as a separate argument, so no POSIX shell parses it; on Windows
// `cmd` still does, hence the caller (`cmd_server`) must only hand in
// `http://127.0.0.1:PORT/`.
fn open_url(url string) {
	$if macos {
		os.exec(['open', url])
	} $else $if linux {
		os.exec(['xdg-open', url])
	} $else $if windows {
		os.exec(['cmd', '/c', 'start', url])
	} $else {
		// no opener known for this OS
	}
}

// The dev server watches by polling: V has no portable filesystem
// notification API, and a stat() sweep over one site's sources is cheap
// enough at this cadence.
const watch_interval = 400 * time.millisecond

// How long the tree must stay still before a rebuild starts.
const watch_debounce = 150 * time.millisecond

// Bounds the source walk. The walk follows symlinks (themes/_shared is
// one), so this is what keeps a link loop finite.
const watch_max_depth = 12

// Where the browser asks for the current build generation. Prefixed with
// `__verne` so it cannot collide with a page: no permalink starts with an
// underscore.
const reload_endpoint = '/__verne/reload'

// The poller injected into every served page while watching. Kept free of
// template literals — `${'$'}{...}` inside a V string is interpolation, not
// JavaScript — and free of external assets, so nothing is added to the
// built output.
const livereload_snippet = '<script data-verne-livereload>\n(function () {\n  var loaded = null;\n  function poll() {\n    fetch("${reload_endpoint}", { cache: "no-store" })\n      .then(function (r) { return r.ok ? r.text() : null })\n      .then(function (id) {\n        if (id === null) return\n        if (loaded === null) loaded = id\n        else if (id !== loaded) { location.reload(); return }\n        setTimeout(poll, 500)\n      })\n      .catch(function () { setTimeout(poll, 1000) })\n  }\n  poll()\n})()\n</script>\n'

// inject_livereload puts the poller just before </body>, or at the end of
// the document when a page has no body tag.
fn inject_livereload(html string) string {
	if idx := html.to_lower().last_index('</body>') {
		return html[..idx] + livereload_snippet + html[idx..]
	}
	return html + livereload_snippet
}

struct FileHandler {
	root string
	live &LiveReload = unsafe { nil }
}

fn (h FileHandler) handle(req http.Request) http.Response {
	mut path := req.url
	if pos := path.index('?') {
		path = path[..pos]
	}
	if path == reload_endpoint {
		if h.live == unsafe { nil } {
			return http.new_response(
				status: .not_found
				body:   '404 not found'
				header: text_header()
			)
		}
		return http.new_response(
			status: .ok
			body:   h.live.current().str()
			header: no_store_header()
		)
	}
	decoded := urllib.query_unescape(path) or { path }
	clean := decoded.trim_left('/')
	if clean.contains('..') {
		return http.new_response(
			status: .forbidden
			body:   'forbidden'
			header: text_header()
		)
	}
	mut full := os.join_path(h.root, clean)
	if os.is_dir(full) {
		full = os.join_path(full, 'index.html')
	}
	mut status := http.Status.ok
	if !os.is_file(full) {
		status = .not_found
		full = os.join_path(h.root, '404.html')
		if !os.is_file(full) {
			return http.new_response(
				status: status
				body:   '404 not found'
				header: text_header()
			)
		}
	}
	body := os.read_file(full) or {
		return http.new_response(
			status: .internal_server_error
			body:   'read error'
			header: text_header()
		)
	}
	if h.live != unsafe { nil } && os.file_ext(full) == '.html' {
		// The page must not be cached, or a reload would replay the copy
		// the browser already has instead of the one just rebuilt.
		mut header := header_for(full)
		header.add(.cache_control, 'no-store')
		return http.new_response(
			status: status
			body:   inject_livereload(body)
			header: header
		)
	}
	return http.new_response(
		status: status
		body:   body
		header: header_for(full)
	)
}

fn no_store_header() http.Header {
	mut h := text_header()
	h.add(.cache_control, 'no-store')
	return h
}

fn header_for(path string) http.Header {
	mime := match os.file_ext(path) {
		'.html' { 'text/html; charset=utf-8' }
		'.css' { 'text/css; charset=utf-8' }
		'.js' { 'application/javascript; charset=utf-8' }
		'.json' { 'application/json' }
		'.svg' { 'image/svg+xml' }
		'.png' { 'image/png' }
		'.jpg', '.jpeg' { 'image/jpeg' }
		'.webp' { 'image/webp' }
		'.woff2' { 'font/woff2' }
		'.xml' { 'application/xml; charset=utf-8' }
		'.txt' { 'text/plain; charset=utf-8' }
		'.md' { 'text/markdown; charset=utf-8' }
		else { 'application/octet-stream' }
	}

	mut h := http.new_header()
	h.add(.content_type, mime)
	h.add_custom('X-Content-Type-Options', 'nosniff') or {}
	return h
}

fn text_header() http.Header {
	mut h := http.new_header()
	h.add(.content_type, 'text/plain; charset=utf-8')
	return h
}

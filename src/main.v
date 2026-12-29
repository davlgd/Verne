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

fn scaffold_config(title string, theme string, base_url string, locale string, tagline string) string {
	tag := if tagline == '' { 'A small place on the web.' } else { tagline }
	return 'title: ${yaml_escape(title)}\nbaseURL: ${yaml_escape(base_url)}\nlocale: ${yaml_escape(locale)}\ntheme: ${yaml_escape(theme)}\n\npermalinks:\n  posts: "/posts/:slug/"\n\nparams:\n  tagline: ${yaml_escape(tag)}\n\n  # How many posts to show on the home page. Anything past this number\n  # is reachable from the "All writing →" link. Default: 5.\n  recent_posts_limit: 5\n'
}

// yaml_escape produces a safely-quoted YAML scalar. Plain identifiers stay
// bare; anything containing whitespace, quotes, colons, or leading/trailing
// punctuation gets wrapped in double quotes with `\` and `"` escaped.
fn yaml_escape(s string) string {
	if s == '' {
		return '""'
	}
	// YAML indicators at the start of a scalar change its parse type
	// (`- foo` becomes a sequence, `? foo` a complex key, `[`/`{` flow
	// collections, `*`/`&` aliases, `!` a tag, `|`/`>` block scalars,
	// `@`/`` ` `` reserved, `%` a directive). Always quote when the first
	// byte is one of those, even if the rest is harmless.
	mut needs_quotes := s[0] in [u8(`-`), `?`, `[`, `]`, `{`, `}`, `,`, `*`, `&`, `!`, `|`, `>`,
		`@`, `\``, `%`]
	// Without quotes, these words are booleans, or nothing.
	if s.to_lower() in ['true', 'false', 'yes', 'no', 'on', 'off', 'null', '~'] {
		needs_quotes = true
	}
	if !needs_quotes {
		for c in s {
			if c == ` ` || c == `:` || c == `#` || c == `'` || c == `"` || c == `\\` || c < 0x20 {
				needs_quotes = true
				break
			}
		}
	}
	if !needs_quotes {
		return s
	}
	mut out := '"'
	for c in s {
		match c {
			`"` {
				out += '\\"'
			}
			`\\` {
				out += '\\\\'
			}
			`\n` {
				out += '\\n'
			}
			`\r` {
				out += '\\r'
			}
			`\t` {
				out += '\\t'
			}
			else {
				if c < 0x20 {
					out += '\\x${c:02x}'
				} else {
					out += c.ascii_str()
				}
			}
		}
	}
	out += '"'
	return out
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

fn scaffold_theme_files() map[string]string {
	return {
		'templates/index.html':           scaffold_tpl_index()
		'templates/_default/single.html': scaffold_tpl_single()
		'templates/_default/list.html':   scaffold_tpl_list()
		'templates/partials/head.html':   scaffold_tpl_head()
		'templates/partials/header.html': scaffold_tpl_header()
		'templates/partials/footer.html': scaffold_tpl_footer()
		'assets/css/fonts.css':           '/* Default theme uses the system font stack. */\n'
		'assets/css/style.css':           scaffold_css()
		'assets/js/app.js':               '/* Default theme JS placeholder. */\n'
	}
}

fn scaffold_tpl_index() string {
	return '<!doctype html>
<html lang="{{ site.language }}">
<head>
{% include "partials/head.html" %}
</head>
<body>
{% include "partials/header.html" %}
<main id="main" class="container">
  <section class="lede">
    <h1>{{ site.title }}</h1>
    {%- if site.params.tagline %}
    <p>{{ site.params.tagline }}</p>
    {%- endif %}
  </section>
  <section class="entries" aria-labelledby="entries-title">
    <h2 id="entries-title" class="eyebrow">Recent writing</h2>
    <ol class="entry-list" reversed>
      {%- for p in site.recent_posts %}
      <li class="entry">
        <a class="entry-link" href="{{ p.relpermalink }}">
          {% if p.date %}<time class="entry-date" datetime="{{ p.date | format_date("2006-01-02") }}">{{ p.date | format_date("Jan 2, 2006") }}</time>{% else %}<span class="entry-date"></span>{% endif %}
          <span class="entry-title">{{ p.title }}</span>
        </a>
        {%- if p.description %}
        <p class="entry-summary">{{ p.description }}</p>
        {%- endif %}
      </li>
      {%- endfor %}
    </ol>
    {%- if site.has_more_posts %}
    <p class="see-all"><a href="/posts/">All posts →</a></p>
    {%- endif %}
  </section>
</main>
{% include "partials/footer.html" %}
</body>
</html>
'
}

fn scaffold_tpl_single() string {
	return '<!doctype html>
<html lang="{{ site.language }}">
<head>
{% include "partials/head.html" %}
</head>
<body>
{% include "partials/header.html" %}
<main id="main" class="container">
  <article class="prose">
    <header class="prose-head">
      <h1>{{ page.title }}</h1>
      {%- if page.section == "posts" %}
      <p class="prose-meta">
        {%- if page.date %}
        <time datetime="{{ page.date | format_date("2006-01-02") }}">{{ page.date | format_date("January 2, 2006") }}</time>
        <span class="sep" aria-hidden="true">/</span>
        {%- endif %}
        <span>{{ page.reading_time }} min</span>
        {%- if page.tags %}
        <span class="sep" aria-hidden="true">/</span>
        <span class="prose-tags">
          {%- for t in page.tags -%}
          {%- if not loop.first %}, {% endif -%}
          <span>{{ t }}</span>
          {%- endfor -%}
        </span>
        {%- endif %}
      </p>
      {%- endif %}
    </header>
    <div class="prose-body">
      {{ page.content }}
    </div>
  </article>
  {%- if page.section == "posts" and ((page.prev_in_section is defined and page.prev_in_section is not none) or (page.next_in_section is defined and page.next_in_section is not none)) %}
  <nav class="prose-nav" aria-label="Adjacent posts">
    {%- if page.prev_in_section is defined and page.prev_in_section is not none %}
    <a class="prose-nav-prev" rel="prev" href="{{ page.prev_in_section.relpermalink }}">
      <span class="prose-nav-eyebrow">Earlier</span>
      <span class="prose-nav-title">{{ page.prev_in_section.title }}</span>
    </a>
    {%- endif %}
    {%- if page.next_in_section is defined and page.next_in_section is not none %}
    <a class="prose-nav-next" rel="next" href="{{ page.next_in_section.relpermalink }}">
      <span class="prose-nav-eyebrow">Later</span>
      <span class="prose-nav-title">{{ page.next_in_section.title }}</span>
    </a>
    {%- endif %}
  </nav>
  {%- endif %}
</main>
{% include "partials/footer.html" %}
</body>
</html>
'
}

fn scaffold_tpl_list() string {
	return '<!doctype html>
<html lang="{{ site.language }}">
<head>
{% include "partials/head.html" %}
</head>
<body>
{% include "partials/header.html" %}
<main id="main" class="container">
  <section class="lede">
    <h1>{{ page.title }}</h1>
    {%- if page.description %}
    <p>{{ page.description }}</p>
    {%- endif %}
  </section>
  {%- if page.content %}
  <div class="prose-body lede-body">{{ page.content }}</div>
  {%- endif %}
  <ol class="entry-list" reversed>
    {%- for p in page.pages %}
    <li class="entry">
      <a class="entry-link" href="{{ p.relpermalink }}">
        {% if p.date %}<time class="entry-date" datetime="{{ p.date | format_date("2006-01-02") }}">{{ p.date | format_date("Jan 2, 2006") }}</time>{% else %}<span class="entry-date"></span>{% endif %}
        <span class="entry-title">{{ p.title }}</span>
      </a>
      {%- if p.description %}
      <p class="entry-summary">{{ p.description }}</p>
      {%- endif %}
    </li>
    {%- endfor %}
  </ol>
</main>
{% include "partials/footer.html" %}
</body>
</html>
'
}

fn scaffold_tpl_head() string {
	return '<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<meta name="color-scheme" content="light dark">
<meta name="theme-color" content="#fbfaf7" media="(prefers-color-scheme: light)">
<meta name="theme-color" content="#0f1012" media="(prefers-color-scheme: dark)">
<title>{% if not page.is_home %}{{ page.title }} · {% endif %}{{ site.title }}</title>
<meta name="description" content="{{ page.meta_description }}">
<meta name="generator" content="{{ site.generator }}">
<link rel="canonical" href="{{ page.permalink }}">
<link rel="alternate" type="application/rss+xml" title="{{ site.title }}" href="/index.xml">
<meta property="og:type" content="{{ page.og_type }}">
<meta property="og:title" content="{{ page.title }}">
<meta property="og:description" content="{{ page.meta_description }}">
<meta property="og:url" content="{{ page.permalink }}">
<meta property="og:site_name" content="{{ site.title }}">
<meta property="og:locale" content="{{ site.language_code }}">
<meta name="twitter:card" content="summary">
<link rel="stylesheet" href="{{ assets.css_url }}" integrity="{{ assets.css_integrity }}" crossorigin="anonymous">
<script defer src="{{ assets.js_url }}" integrity="{{ assets.js_integrity }}" crossorigin="anonymous"></script>
'
}

fn scaffold_tpl_header() string {
	return '<a class="skip-link" href="#main">Skip to content</a>
<header class="site-header" role="banner">
  <div class="container row">
    <a class="brand" href="/" rel="home">{{ site.title }}</a>
    <nav aria-label="Primary">
      <a href="/"{% if page.is_home %} aria-current="page"{% endif %}>Home</a>
      <a href="/posts/"{% if page.section == "posts" %} aria-current="page"{% endif %}>Posts</a>
      <a href="/about/"{% if page.relpermalink == "/about/" %} aria-current="page"{% endif %}>About</a>
    </nav>
  </div>
</header>
'
}

fn scaffold_tpl_footer() string {
	return '<footer class="site-footer" role="contentinfo">
  <div class="container row">
    <p class="copyright">© {{ now.year }} {{ site.title }}</p>
    <p class="colophon"><a href="/index.xml" rel="alternate" type="application/rss+xml">RSS</a></p>
  </div>
</footer>
'
}

fn scaffold_css() string {
	return '/*
  Verne default theme.
  An editorial, sober scaffold — meant to read well first, look styled second.
  Pick your accent in `:root` and the rest follows.
*/

/* --------------------------------------------------------------------------
   Tokens
   -------------------------------------------------------------------------- */

:root {
  /* Type. We stay on the system stack (cleaner across OSes than yet another
     web font swap) and lean on OpenType for the typographic finish. */
  --font-ui: ui-sans-serif, system-ui, -apple-system, "Segoe UI", Roboto,
             "Helvetica Neue", Arial, sans-serif;
  --font-prose: "Iowan Old Style", "Source Serif Pro", "Apple Garamond",
                Cambria, Georgia, serif;
  --font-mono: ui-monospace, "SF Mono", "JetBrains Mono", "Fira Code",
               "Cascadia Code", Menlo, Consolas, monospace;

  /* Modular scale, manually picked — not a generated 1.25 ramp. */
  --step-0:  1.0625rem;   /* 17px body UI */
  --step-prose: 1.125rem; /* 18px article body */
  --step-1:  1.1875rem;
  --step-2:  1.4375rem;
  --step-3:  1.75rem;
  --step-4:  2.375rem;
  --step-display: clamp(2.375rem, 4.5vw + 1rem, 3.5rem);

  --leading-tight: 1.18;
  --leading-snug: 1.35;
  --leading-prose: 1.7;
  --measure: 38rem;       /* prose measure — about 70 characters */
  --gutter: clamp(1.25rem, 4vw, 2rem);

  /* Light palette — warm off-white, deep slate ink, indigo-aubergine accent.
     Contrast on --bg: ink 14:1, ink-muted 5.5:1, ink-faint 4.6:1 (all WCAG AA). */
  --bg: #fbfaf7;
  --bg-sunk: #f3f1eb;
  --ink: #1d1d1f;
  --ink-muted: #56544f;
  --ink-faint: #6e6b65;
  --rule: #d8d4ca;
  --rule-soft: #ece8de;
  --accent: oklch(45% 0.15 280);
  --accent-ink: oklch(38% 0.13 280);
  --selection: oklch(82% 0.10 280 / 0.6);
}

@media (prefers-color-scheme: dark) {
  :root {
    --bg: #0f1012;
    --bg-sunk: #16181b;
    --ink: #e8e6e1;
    --ink-muted: #b1ada4;
    --ink-faint: #8b8780;
    --rule: #2c2e32;
    --rule-soft: #1c1e21;
    --accent: oklch(78% 0.13 270);
    --accent-ink: oklch(86% 0.10 270);
    --selection: oklch(60% 0.12 270 / 0.5);
  }
}

/* --------------------------------------------------------------------------
   Reset
   -------------------------------------------------------------------------- */

*, *::before, *::after { box-sizing: border-box; }
* { margin: 0; }

html {
  -webkit-text-size-adjust: 100%;
  text-rendering: optimizeLegibility;
  font-feature-settings: "kern", "liga", "calt";
  font-variant-ligatures: common-ligatures contextual;
}

body {
  font-family: var(--font-ui);
  font-size: var(--step-0);
  line-height: var(--leading-snug);
  color: var(--ink);
  background: var(--bg);
  -webkit-font-smoothing: antialiased;
  -moz-osx-font-smoothing: grayscale;
  display: flex;
  flex-direction: column;
  min-height: 100svh;
  padding-inline: env(safe-area-inset-left) env(safe-area-inset-right);
}

::selection { background: var(--selection); }

img, svg, video { max-width: 100%; display: block; }
hr { border: 0; border-top: 1px solid var(--rule); margin-block: 2.5rem; }
:focus { outline: none; }
:focus-visible {
  outline: 2px solid var(--accent);
  outline-offset: 3px;
  border-radius: 2px;
}

a {
  color: inherit;
  text-decoration-color: var(--ink-faint);
  text-decoration-thickness: 1px;
  text-underline-offset: 0.18em;
  text-decoration-skip-ink: auto;
  transition: text-decoration-color 120ms ease, color 120ms ease;
}
a:hover { color: var(--accent-ink); text-decoration-color: currentColor; }

/* --------------------------------------------------------------------------
   Layout primitives
   -------------------------------------------------------------------------- */

.container {
  width: 100%;
  max-width: 56rem;
  margin-inline: auto;
  padding-inline: var(--gutter);
}
.row {
  display: flex;
  align-items: baseline;
  justify-content: space-between;
  gap: 1.5rem;
  flex-wrap: wrap;
}

.skip-link {
  position: absolute;
  top: 0.5rem;
  left: 0.5rem;
  padding: 0.5rem 0.875rem;
  background: var(--ink);
  color: var(--bg);
  text-decoration: none;
  font-size: 0.875rem;
  border-radius: 4px;
  transform: translateY(-150%);
  transition: transform 100ms ease;
  z-index: 50;
}
.skip-link:focus { transform: translateY(0); }

/* --------------------------------------------------------------------------
   Header & footer
   -------------------------------------------------------------------------- */

.site-header {
  padding-block: 1.75rem 1.25rem;
  border-bottom: 1px solid var(--rule-soft);
}
.site-header .brand {
  font-family: var(--font-ui);
  font-size: 0.875rem;
  font-weight: 600;
  letter-spacing: 0.06em;
  text-transform: uppercase;
  text-decoration: none;
  color: var(--ink);
}
.site-header .brand:hover { color: var(--accent-ink); }
.site-header nav {
  display: flex;
  gap: 1.5rem;
  font-size: 0.9375rem;
}
.site-header nav a {
  text-decoration: none;
  color: var(--ink-muted);
  padding-block: 0.125rem;
  border-bottom: 1px solid transparent;
}
.site-header nav a:hover { color: var(--ink); }
.site-header nav a[aria-current="page"] {
  color: var(--ink);
  border-bottom-color: var(--ink);
}

.site-footer {
  margin-top: auto;
  padding-block: 2rem 2.5rem;
  border-top: 1px solid var(--rule-soft);
  color: var(--ink-faint);
  font-size: 0.8125rem;
}
.site-footer .copyright { letter-spacing: 0.02em; }
.site-footer a {
  text-decoration: underline;
  text-decoration-color: var(--rule);
}
.site-footer a:hover { text-decoration-color: currentColor; }

/* --------------------------------------------------------------------------
   Main column
   -------------------------------------------------------------------------- */

main.container {
  flex: 1;
  padding-block: clamp(2.5rem, 6vw, 5rem) clamp(3rem, 8vw, 6rem);
}

/* --------------------------------------------------------------------------
   Lede (home / list intro)
   -------------------------------------------------------------------------- */

.lede {
  max-width: 32rem;
  margin-bottom: clamp(2.5rem, 6vw, 4.5rem);
}
.lede h1 {
  font-family: var(--font-ui);
  font-size: var(--step-display);
  font-weight: 600;
  line-height: var(--leading-tight);
  letter-spacing: -0.025em;
  text-wrap: balance;
  color: var(--ink);
}
.lede p {
  margin-top: 1rem;
  font-family: var(--font-prose);
  font-size: var(--step-2);
  line-height: 1.45;
  color: var(--ink-muted);
  text-wrap: pretty;
}
.lede-body { margin-bottom: clamp(2rem, 4vw, 3rem); max-width: var(--measure); }

.eyebrow {
  font-family: var(--font-ui);
  font-size: 0.75rem;
  font-weight: 600;
  letter-spacing: 0.12em;
  text-transform: uppercase;
  color: var(--ink-faint);
  margin-bottom: 1.25rem;
}

/* --------------------------------------------------------------------------
   Entry list (editorial: date in margin on desktop, stacked on mobile)
   -------------------------------------------------------------------------- */

.entry-list {
  list-style: none;
  padding: 0;
  border-top: 1px solid var(--rule-soft);
}
.entry {
  padding-block: 1.5rem;
  border-bottom: 1px solid var(--rule-soft);
}
.entry-link {
  display: grid;
  grid-template-columns: 1fr;
  gap: 0.25rem;
  align-items: baseline;
  text-decoration: none;
  color: inherit;
}
.entry-date {
  font-family: var(--font-ui);
  font-size: 0.8125rem;
  letter-spacing: 0.04em;
  font-variant-numeric: tabular-nums;
  text-transform: uppercase;
  color: var(--ink-faint);
}
.entry-title {
  font-family: var(--font-ui);
  font-size: var(--step-2);
  font-weight: 600;
  letter-spacing: -0.015em;
  line-height: var(--leading-snug);
  color: var(--ink);
  text-wrap: balance;
}
.entry-link:hover .entry-title {
  color: var(--accent-ink);
  text-decoration: underline;
  text-decoration-thickness: 1px;
  text-underline-offset: 0.2em;
}
.entry-summary {
  margin-top: 0.5rem;
  font-family: var(--font-prose);
  font-size: var(--step-0);
  line-height: 1.55;
  color: var(--ink-muted);
  max-width: var(--measure);
  text-wrap: pretty;
}

@media (min-width: 48rem) {
  .entry-link {
    grid-template-columns: 7.5rem minmax(0, 1fr);
    column-gap: 2.5rem;
  }
  .entry-date { padding-top: 0.35rem; }
  .entry-summary { padding-inline-start: calc(7.5rem + 2.5rem); }
}

.see-all {
  margin-top: 2rem;
  font-family: var(--font-ui);
  font-size: 0.9375rem;
}
.see-all a {
  color: var(--ink-muted);
  text-decoration-color: var(--rule);
  letter-spacing: 0.01em;
}
.see-all a:hover { color: var(--accent-ink); text-decoration-color: currentColor; }

/* --------------------------------------------------------------------------
   Prose (article body)
   -------------------------------------------------------------------------- */

.prose { max-width: var(--measure); }
.prose-head { margin-bottom: 2rem; }
.prose-head h1 {
  font-family: var(--font-ui);
  font-size: var(--step-4);
  font-weight: 600;
  line-height: var(--leading-tight);
  letter-spacing: -0.02em;
  text-wrap: balance;
  color: var(--ink);
}
.prose-meta {
  margin-top: 0.875rem;
  display: flex;
  flex-wrap: wrap;
  gap: 0.5rem 0.75rem;
  align-items: baseline;
  font-family: var(--font-ui);
  font-size: 0.8125rem;
  letter-spacing: 0.04em;
  text-transform: uppercase;
  color: var(--ink-faint);
}
.prose-meta time { font-variant-numeric: tabular-nums; }
.prose-meta .sep { color: var(--ink-faint); opacity: 0.5; }
.prose-meta .prose-tags { text-transform: none; letter-spacing: 0.02em; font-style: italic; }

.prose-body {
  font-family: var(--font-prose);
  font-size: var(--step-prose);
  line-height: var(--leading-prose);
  color: var(--ink);
  hyphens: auto;
  -webkit-hyphens: auto;
  text-wrap: pretty;
}
.prose-body > * + * { margin-top: 1.1em; }
.prose-body h2,
.prose-body h3,
.prose-body h4 {
  font-family: var(--font-ui);
  font-weight: 600;
  letter-spacing: -0.015em;
  line-height: var(--leading-snug);
  color: var(--ink);
  margin-top: 2.25em;
  text-wrap: balance;
}
.prose-body h2 { font-size: var(--step-3); }
.prose-body h3 { font-size: var(--step-2); }
.prose-body h4 { font-size: var(--step-1); }
.prose-body h2 a.anchor,
.prose-body h3 a.anchor,
.prose-body h4 a.anchor {
  margin-inline-start: 0.4em;
  color: var(--ink-faint);
  font-weight: 400;
  text-decoration: none;
  opacity: 0;
  transition: opacity 100ms ease;
}
.prose-body h2:hover a.anchor,
.prose-body h3:hover a.anchor,
.prose-body h4:hover a.anchor { opacity: 1; }

.prose-body p { text-wrap: pretty; }
.prose-body a {
  color: var(--accent-ink);
  text-decoration-color: var(--accent);
  text-decoration-thickness: 1px;
  text-underline-offset: 0.22em;
}
.prose-body a:hover { text-decoration-thickness: 2px; }

.prose-body blockquote {
  margin-inline: 0;
  padding-inline-start: 1.25rem;
  border-inline-start: 2px solid var(--ink-faint);
  font-style: italic;
  color: var(--ink-muted);
}
.prose-body blockquote > * + * { margin-top: 0.6em; }

.prose-body ul, .prose-body ol { padding-inline-start: 1.4em; }
.prose-body li + li { margin-top: 0.25em; }
.prose-body li > :is(* + p, ul, ol, blockquote, .code-wrap) { margin-top: 0.5em; }
.prose-body li::marker { color: var(--ink-faint); }

.prose-body :not(pre) > code {
  font-family: var(--font-mono);
  font-size: 0.85em;
  padding: 0.1em 0.4em;
  background: var(--bg-sunk);
  border: 1px solid var(--rule-soft);
  border-radius: 3px;
  hyphens: none;
}
.prose-body pre {
  font-family: var(--font-mono);
  font-size: 0.875rem;
  line-height: 1.55;
  background: var(--bg-sunk);
  color: var(--ink);
  border: 1px solid var(--rule-soft);
  border-radius: 4px;
  padding: 1rem 1.125rem;
  overflow-x: auto;
  hyphens: none;
}
.prose-body pre code { font-size: inherit; padding: 0; background: none; border: none; }

.prose-body figure { margin-block: 2em; }
.prose-body figcaption {
  margin-top: 0.5rem;
  font-family: var(--font-ui);
  font-size: 0.8125rem;
  color: var(--ink-faint);
  text-align: center;
}

.prose-body img {
  border-radius: 2px;
  max-width: 100%;
  height: auto;
}

.prose-body table {
  width: 100%;
  border-collapse: collapse;
  font-size: 0.95em;
}
.prose-body th, .prose-body td {
  text-align: start;
  padding: 0.5rem 0.75rem;
  border-bottom: 1px solid var(--rule-soft);
}
.prose-body th {
  font-family: var(--font-ui);
  font-weight: 600;
  letter-spacing: 0.02em;
  color: var(--ink);
}

/* --------------------------------------------------------------------------
   Prev / next
   -------------------------------------------------------------------------- */

.prose-nav {
  display: grid;
  grid-template-columns: 1fr 1fr;
  gap: 1.5rem;
  margin-top: clamp(3rem, 6vw, 5rem);
  padding-top: 2rem;
  border-top: 1px solid var(--rule-soft);
  max-width: var(--measure);
}
.prose-nav a {
  display: flex;
  flex-direction: column;
  gap: 0.25rem;
  text-decoration: none;
  color: var(--ink);
}
.prose-nav-eyebrow {
  font-family: var(--font-ui);
  font-size: 0.75rem;
  letter-spacing: 0.1em;
  text-transform: uppercase;
  color: var(--ink-faint);
}
.prose-nav-title {
  font-family: var(--font-ui);
  font-size: var(--step-1);
  font-weight: 600;
  letter-spacing: -0.01em;
  text-wrap: balance;
}
.prose-nav-prev .prose-nav-eyebrow::before { content: "← "; }
.prose-nav-next { text-align: end; align-items: flex-end; }
.prose-nav-next .prose-nav-eyebrow::after { content: " →"; }
.prose-nav a:hover .prose-nav-title {
  color: var(--accent-ink);
  text-decoration: underline;
  text-decoration-thickness: 1px;
  text-underline-offset: 0.22em;
}

@media (max-width: 36rem) {
  .prose-nav { grid-template-columns: 1fr; }
  .prose-nav-next { text-align: start; align-items: flex-start; }
}

/* --------------------------------------------------------------------------
   Motion & print
   -------------------------------------------------------------------------- */

@media (prefers-reduced-motion: reduce) {
  *, *::before, *::after {
    animation-duration: 0.01ms !important;
    animation-iteration-count: 1 !important;
    transition-duration: 0.01ms !important;
    scroll-behavior: auto !important;
  }
}

@media print {
  :root { --bg: #ffffff; --ink: #000; --ink-muted: #444; --rule: #ccc; }
  body { font-size: 11pt; line-height: 1.5; }
  .site-header nav, .site-footer .colophon, .skip-link, .prose-nav { display: none; }
  a { text-decoration: underline; }
  .prose-body a::after { content: " (" attr(href) ")"; font-size: 0.85em; color: #666; }
  .prose-body pre, .prose-body :not(pre) > code { border: 1px solid #ccc; background: none; }
  h1, h2, h3 { page-break-after: avoid; break-after: avoid; }
  pre, blockquote, figure { page-break-inside: avoid; break-inside: avoid; }
}

/* Tighten on narrow screens (no need to override font sizes — clamp does the job). */
@media (max-width: 32rem) {
  .site-header .container.row { flex-direction: column; align-items: flex-start; gap: 0.5rem; }
}
'
}

fn scaffold_content_files() map[string]string {
	return {
		'content/posts/_index.md':      scaffold_posts_index()
		'content/posts/hello-verne.md': scaffold_post()
		'content/about.md':             scaffold_about()
	}
}

fn scaffold_posts_index() string {
	return '---
title: Posts
description: All posts on this site, newest first.
---

Everything I have written so far. Newest posts come first.
'
}

fn scaffold_post() string {
	return '---
title: Hello, Verne
date: 2026-01-01T00:00:00Z
description: First post on a freshly scaffolded Verne site.
tags:
  - intro
  - meta
---

Welcome to your new Verne site. This file lives in `content/posts/` and was
created by `verne init`. Edit it, drop a few more `.md` files next to it, and
run `verne server` to preview your changes locally.

## What just happened?

`verne init` scaffolded:

- a `content/` tree with this post, a section index, and an About page,
- a `themes/default/` theme with a small but presentable CSS bundle,
- a `verne.yaml` already wired to the theme.

## Next steps

1. Edit this post.
2. Add another file in `content/posts/` — front matter with `title`, `date`,
   `description` is enough.
3. Customise the theme under `themes/default/` or swap it via the `theme:`
   key in `verne.yaml`.
'
}

fn scaffold_about() string {
	return '---
title: About
description: A page about this site and its author.
---

This is a regular content page, sitting at the root of `content/` rather than
inside a section. It renders through the same `_default/single.html` template
as a post, just without the date and prev/next navigation.

Edit `content/about.md` to replace this text.
'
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

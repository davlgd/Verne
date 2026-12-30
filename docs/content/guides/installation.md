---
title: "Installation"
description: "Download the Verne binary, or build it from source in a few seconds."
---

Verne is distributed as a single binary written in [V](https://github.com/vlang/v).
It links against `libgc` (provided by V) and depends on one external
runtime tool: the [`chroma`](https://github.com/alecthomas/chroma)
command-line binary, used for code-fence syntax highlighting.

## Download a binary

Each [release](https://github.com/davlgd/Verne/releases) since 0.3.0 comes
with a binary for Linux (x86_64 and ARM64) and macOS (ARM64), and its
checksums. The Linux binaries need a recent glibc: on Alpine, on an older
distribution where they do not start, or on another system, build Verne from
source.

```bash
FILE="verne-$(uname -s | tr '[:upper:]' '[:lower:]')-$(uname -m)"
URL="https://github.com/davlgd/Verne/releases/latest/download/$FILE"
curl -fL -O "$URL" -O "$URL.sha256"
(shasum -a 256 -c "$FILE.sha256" || sha256sum -c "$FILE.sha256") &&
  mv "$FILE" verne &&
  chmod +x verne &&
  ./verne version
```

Then move it somewhere on `$PATH`, such as `/usr/local/bin/` or
`~/.local/bin/`.

## Build from source

```bash
git clone https://github.com/davlgd/Verne
cd Verne
mise run prod        # or: v -prod -o verne src/
./verne version      # → verne 0.4.0
```

The repository ships a [`mise`](https://mise.jdx.dev/) task file. If you do
not use mise, the underlying command is `v -prod -o verne src/`. Either way,
you end up with a `./verne` binary — fully self-contained, statically linked
against `libgc`, under 4 MB.

Move it somewhere on `$PATH` (`/usr/local/bin/`, `~/.local/bin/`, or
similar) when you are happy with it.

## Runtime dependency: `chroma`

Code-fence syntax highlighting is delegated to the external
[`chroma`](https://github.com/alecthomas/chroma) binary. `verne build`
and `verne server` check at launch that `chroma` is runnable; if it is
not, they exit with a pointer to its install docs. Compiling Verne
itself does not need `chroma`.

### Installing `chroma`

On macOS:

```bash
brew install chroma
```

On Linux:

```bash
go install github.com/alecthomas/chroma/v2/cmd/chroma@latest
# or download a pre-built binary from https://github.com/alecthomas/chroma/releases
```

### `$VERNE_CHROMA_PATH`

By default, Verne looks for `chroma` on `$PATH`. The `$VERNE_CHROMA_PATH`
environment variable overrides that lookup with a directory; the
special value `.` means "next to the `verne` binary":

```bash
VERNE_CHROMA_PATH=/opt/tools/bin verne build
VERNE_CHROMA_PATH=. verne build       # chroma alongside ./verne
```

Useful for sandboxed environments and CI runners where you ship both
binaries together.

## Verifying the install

```bash
verne version
# verne 0.4.0
```

If you see the version line, you are done. Move on to
[Quick start](../quick-start/).

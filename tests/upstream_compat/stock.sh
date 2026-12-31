#!/usr/bin/env bash
# Builds a harness of `tier2` or `tier3` with stock Odin, against upstream's own packages.
#
#   stock.sh <host odin> <package> <directory to build in> [flags for the host odin]     leaves <directory>/stock
#
# The harness is the same file: only the three words that lend a value read differently. The port in it is replaced by
# `stock/<port>/`, which hands every call on to `core:`. Works with the sed of GNU, BSD and Git Bash.
set -eu
host=$1 from=$2 to=$3; shift 3
here=$(cd "$(dirname "$0")" && pwd)
EXE=; case $(uname -s) in MINGW*|MSYS*|CYGWIN*) EXE=.exe;; esac
mkdir -p "$to"; rm -rf "$to/src"; mkdir "$to/src"
for f in "$from"/*.odin; do
	sed -E \
		-e 's/inout ([A-Za-z_0-9]+): \[\]/\1: []/g' \
		-e 's/inout ([A-Za-z_0-9]+): /\1: ^/g' \
		-e 's/inout ([A-Za-z_0-9.]+\[[^],]*:[^],]*\])/\1/g' \
		-e 's/inout /\&/g' \
		-e 's/([(, ])sink ([A-Za-z_])/\1\2/g' "$f" >"$to/src/$(basename "$f")"
done
for port in "$from"/*/; do
	port=$(basename "$port")
	[ ! -d "$here/stock/$port" ] || cp -R "$here/stock/$port" "$to/src/$port"
done
# A harness can ask for a configuration of upstream's: `// stock: -define:NAME=value`.
flags=$(sed -n 's,^// stock: ,,p' "$from/main.odin")
"$host" build "$to/src" -out:"$to/stock$EXE" -o:minimal $flags "$@"

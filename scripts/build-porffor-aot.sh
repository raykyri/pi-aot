#!/usr/bin/env bash
#
# Build Pi as a native binary with stock Porffor alpha-30.
#
# Usage:
#   ./scripts/build-porffor-aot.sh [options]
#
# Options:
#   --porffor <dir>       Porffor checkout (default: $PORFFOR_DIR, or a sibling ../porffor)
#   --opt <0|1|2|3>       C optimization level passed as -O<n> (default: 2)
#   --out <path>          Output binary (default: packages/coding-agent/dist/pi-porffor)
#   --toolchain <dir>     Optional rootless toolchain root (bin/ and prefix/lib/pkgconfig/)
#   --skip-js-build       Reuse an existing packages/coding-agent/dist/cli.js
#   --refresh-models      Run npm run build instead of npm run build:offline
#   -h, --help            Show this help
#
# Environment:
#   PORFFOR_DIR           Same as --porffor
#   PORFFOR_TOOLCHAIN     Same as --toolchain
#   PORFFOR_RUNNER        JS runtime used to launch Porffor (default: bun, else node)

set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
PORFFOR=${PORFFOR_DIR:-}
OPT=2
OUT="$ROOT/packages/coding-agent/dist/pi-porffor"
TOOLCHAIN=${PORFFOR_TOOLCHAIN:-}
SKIP_JS=0
REFRESH_MODELS=0

usage() {
	sed -n '3,20p' "$0" | sed 's/^# \{0,1\}//'
}

while [[ $# -gt 0 ]]; do
	case "$1" in
		--porffor)
			PORFFOR=${2:?--porffor requires a directory}
			shift 2
			;;
		--opt)
			OPT=${2:?--opt requires 0, 1, 2, or 3}
			shift 2
			;;
		--out)
			OUT=${2:?--out requires a path}
			shift 2
			;;
		--toolchain)
			TOOLCHAIN=${2:?--toolchain requires a directory}
			shift 2
			;;
		--skip-js-build)
			SKIP_JS=1
			shift
			;;
		--refresh-models)
			REFRESH_MODELS=1
			shift
			;;
		-h|--help)
			usage
			exit 0
			;;
		*)
			echo "Unknown option: $1" >&2
			usage >&2
			exit 2
			;;
	esac
done

case "$OPT" in
	0|1|2|3) ;;
	*)
		echo "--opt must be 0, 1, 2, or 3 (got: $OPT)" >&2
		exit 2
		;;
esac

if [[ -z "$PORFFOR" ]]; then
	if [[ -d "$ROOT/../porffor" ]]; then
		PORFFOR=$(cd "$ROOT/../porffor" && pwd)
	else
		echo "Porffor checkout not found. Pass --porffor <dir> or set PORFFOR_DIR." >&2
		exit 1
	fi
fi

PORFFOR=$(cd "$PORFFOR" && pwd)
PORFFOR_ENTRY="$PORFFOR/runtime/index.js"
if [[ ! -f "$PORFFOR_ENTRY" ]]; then
	echo "Porffor entry not found: $PORFFOR_ENTRY" >&2
	exit 1
fi

if [[ -z "$TOOLCHAIN" ]]; then
	for candidate in "$ROOT/../porffor-toolchain" "$HOME/.porffor-toolchain" "$HOME/.local/porffor-toolchain"; do
		if [[ -d "$candidate/bin" ]]; then
			TOOLCHAIN=$candidate
			break
		fi
	done
fi

if [[ -n "$TOOLCHAIN" ]]; then
	TOOLCHAIN=$(cd "$TOOLCHAIN" && pwd)
	if [[ ! -d "$TOOLCHAIN/bin" ]]; then
		echo "Toolchain bin directory not found: $TOOLCHAIN/bin" >&2
		exit 1
	fi
	export PATH="$TOOLCHAIN/bin:$PATH"
	if [[ -d "$TOOLCHAIN/prefix/lib/pkgconfig" ]]; then
		export PKG_CONFIG_PATH="$TOOLCHAIN/prefix/lib/pkgconfig${PKG_CONFIG_PATH:+:$PKG_CONFIG_PATH}"
	fi
	echo "Using rootless toolchain: $TOOLCHAIN"
fi

if ! command -v cc >/dev/null 2>&1 && ! command -v gcc >/dev/null 2>&1; then
	echo "A C compiler (cc or gcc) is required." >&2
	exit 1
fi
if ! command -v c++ >/dev/null 2>&1 && ! command -v g++ >/dev/null 2>&1; then
	echo "A C++ compiler (c++ or g++) is required to link Porffor native binaries." >&2
	echo "See AOT.md for a rootless Zig toolchain that provides c++." >&2
	exit 1
fi
if ! command -v pkg-config >/dev/null 2>&1; then
	echo "pkg-config is required. See AOT.md for a rootless pkg-config shim." >&2
	exit 1
fi

RUNNER=${PORFFOR_RUNNER:-}
if [[ -z "$RUNNER" ]]; then
	if command -v bun >/dev/null 2>&1; then
		RUNNER=bun
	elif command -v node >/dev/null 2>&1; then
		RUNNER=node
	else
		echo "Need bun or node to run Porffor." >&2
		exit 1
	fi
fi

cd "$ROOT"

if [[ "$SKIP_JS" -eq 0 ]]; then
	if [[ "$REFRESH_MODELS" -eq 1 ]]; then
		npm run build
	else
		npm run build:offline
	fi
fi

CLI="$ROOT/packages/coding-agent/dist/cli.js"
if [[ ! -f "$CLI" ]]; then
	echo "Pi JS output not found: $CLI" >&2
	echo "Run without --skip-js-build, after npm install --ignore-scripts." >&2
	exit 1
fi

mkdir -p "$(dirname "$OUT")"
OUT_DIR=$(cd "$(dirname "$OUT")" && pwd)
OUT="$OUT_DIR/$(basename "$OUT")"

echo "Compiling $CLI with $RUNNER $PORFFOR_ENTRY native -O$OPT"
"$RUNNER" "$PORFFOR_ENTRY" native "-O$OPT" "$CLI" -o "$OUT"
echo "Wrote $OUT"

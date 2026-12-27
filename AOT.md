# Build Pi with Porffor (AOT)

The `pi-aot` branch compiles Pi's JavaScript output to a native binary with [Porffor](https://github.com/CanadaHonk/porffor). Stock Porffor `alpha-30` is enough: `process.stdout` resize handling is already upstream, and Pi's TUI listens for `'resize'` on `process.stdout`, not on a standalone `tty.WriteStream`.

## What this branch changes

- `packages/coding-agent/src/core/extensions/static-registry.ts` adds a compile-time extension map. `loadExtensionModule` checks that map before trying to load an extension from disk.
- On Porffor, runtime TypeScript loading through `jiti` is disabled. An extension that is not in the static registry fails with a message naming `core/extensions/static-registry.ts`.
- `packages/coding-agent/src/utils/photon.ts` returns `null` when `WebAssembly` is missing, so image processing is skipped instead of failing to load `@silvia-odwyer/photon-node`.
- `packages/coding-agent/src/extensions/index.ts` leaves out the built-in codemode extension when `WebAssembly` is missing.
- `packages/codemode/src/wasm.ts` rejects with a clear error if codemode is invoked without `WebAssembly`.

These checks do not change normal Node.js behavior, where `WebAssembly` and `jiti` are available.

## Prerequisites

- Node.js 22.19 or newer, and npm, to build Pi's JavaScript.
- Bun to run Porffor `alpha-30`. Porffor's entry uses `node --experimental-import-text`. The Node.js 22.21 on the machine used for this port does not accept that flag, so the verified compile command launches Porffor with Bun.
- A Porffor checkout at tag `alpha-30`.
- A C compiler, a C++ linker (`c++` or `g++`), `pkg-config`, libuv, and OpenSSL development files. If the host has no root access and is missing `c++`, `pkg-config`, or libuv, use the rootless toolchain below.

Install Pi dependencies once:

```bash
npm install --ignore-scripts
```

## Build

From the Pi repository root:

```bash
./scripts/build-porffor-aot.sh --porffor /path/to/porffor
```

The script:

1. Builds Pi with `npm run build:offline`, which reuses existing model data.
2. Compiles `packages/coding-agent/dist/cli.js` with Porffor:

```bash
bun /path/to/porffor/runtime/index.js native -O2 packages/coding-agent/dist/cli.js -o packages/coding-agent/dist/pi-porffor
```

Defaults are `-O2` and `packages/coding-agent/dist/pi-porffor`. Override them with `--opt` and `--out`. `--porffor` can be omitted when `PORFFOR_DIR` is set or a sibling `../porffor` checkout exists. `--skip-js-build` reuses an existing `dist/cli.js`. `--refresh-models` runs `npm run build` instead of `npm run build:offline`.

If a rootless toolchain is present, the script prepends its `bin` directory and `prefix/lib/pkgconfig`. It looks at `--toolchain`, then `PORFFOR_TOOLCHAIN`, then `../porffor-toolchain`, `~/.porffor-toolchain`, and `~/.local/porffor-toolchain`.

```bash
./scripts/build-porffor-aot.sh \
  --porffor /path/to/porffor \
  --toolchain "$HOME/.porffor-toolchain" \
  --opt 2 \
  --out ./pi-porffor
```

Check the result:

```bash
./packages/coding-agent/dist/pi-porffor --version
```

## Static extensions

Edit `packages/coding-agent/src/core/extensions/static-registry.ts` before building the JavaScript output, then rebuild so the registry is included in `dist/cli.js`.

```ts
import type { ExtensionFactory } from "./types.ts";
import myExtension from "./my-extension.ts";

export const staticExtensions: Record<string, ExtensionFactory> = {
	"./my-extension.ts": myExtension,
};
```

Keys may be the path Pi would have loaded, a relative path, or an extension name. The lookup is an exact key match on the path passed to the loader. Rebuild the native binary after changing the registry.

## Known limitations

- Runtime extension loading through `jiti` is unavailable. Extensions must be registered in the static registry before compilation.
- Porffor `alpha-30` has no `WebAssembly`. Codemode is omitted from the built-in extensions, and photon image processing is skipped.
- Porffor `alpha-30` does not provide a `WebSocket` client. Pi's OpenAI Codex Responses transport can use WebSockets and falls back to SSE when the WebSocket connection fails before the stream starts. The transport is a request option, not a CLI flag. Anthropic Messages streaming over HTTPS and SSE was exercised with the native binary against a local mock server.
- `node:http2` in `alpha-30` exports constants and placeholder request/response classes, and does not implement `http2.connect`. Amazon Bedrock's AWS SDK uses an HTTP/2 handler by default. Set `AWS_BEDROCK_FORCE_HTTP1=1` to use HTTP/1.1, or avoid Bedrock on this build until `http2.connect` exists.

## Rootless Zig and libuv toolchain

Use this when the machine has `cc`, `ar`, `ranlib`, `curl`, `tar`, `python3`, and OpenSSL development files, but no root access and no `c++`/`g++`, `pkg-config`, `xz`, `cmake`, `make`, or `libuv` development files.

Everything installs under `$TC`, defaulting to `$HOME/.porffor-toolchain`.

```bash
TC=${PORFFOR_TOOLCHAIN:-"$HOME/.porffor-toolchain"}
mkdir -p "$TC/bin" "$TC/src" "$TC/prefix/include" "$TC/prefix/lib/pkgconfig" "$TC/obj"
```

### Zig

Python's `tarfile` can extract the `.tar.xz` archive when `xz` is not installed.

```bash
ZIG_URL=$(curl -fsSL https://ziglang.org/download/index.json | python3 -c '
import json, sys
d = json.load(sys.stdin)
for k, v in d.items():
    if k != "master" and "x86_64-linux" in v:
        print(v["x86_64-linux"]["tarball"]); break
')
curl -fsSL "$ZIG_URL" -o "$TC/src/zig.tar.xz"
mkdir -p "$TC/zig-tmp"
python3 -c 'import os, tarfile; tarfile.open(os.environ["TC"] + "/src/zig.tar.xz", "r:xz").extractall(os.environ["TC"] + "/zig-tmp", filter="data")'
mv "$TC/zig-tmp"/zig-* "$TC/zig" && rmdir "$TC/zig-tmp" && rm -f "$TC/src/zig.tar.xz"
ln -sf "$TC/zig/zig" "$TC/bin/zig"
printf '#!/bin/sh\nexec "%s/zig/zig" c++ "$@"\n' "$TC" > "$TC/bin/c++"
cp "$TC/bin/c++" "$TC/bin/g++"
chmod +x "$TC/bin/c++" "$TC/bin/g++"
```

The recipe above targets `x86_64-linux`. On another architecture, change the `x86_64-linux` key to the matching Zig download.

### libuv

Build a static `libuv` with `zig cc`. No `cmake` or `make` is required.

```bash
curl -fsSL https://github.com/libuv/libuv/archive/refs/tags/v1.50.0.tar.gz -o "$TC/src/libuv.tar.gz"
tar -xzf "$TC/src/libuv.tar.gz" -C "$TC/src"
mkdir -p "$TC/obj/libuv"
UV_DIR="$TC/src/libuv-1.50.0"
for s in \
  src/fs-poll.c src/idna.c src/inet.c src/random.c src/strscpy.c src/strtok.c \
  src/thread-common.c src/threadpool.c src/timer.c src/uv-common.c src/uv-data-getter-setters.c src/version.c \
  src/unix/async.c src/unix/core.c src/unix/dl.c src/unix/fs.c src/unix/getaddrinfo.c \
  src/unix/getnameinfo.c src/unix/loop-watcher.c src/unix/loop.c src/unix/pipe.c \
  src/unix/poll.c src/unix/process.c src/unix/proctitle.c src/unix/random-devurandom.c \
  src/unix/random-getrandom.c src/unix/random-sysctl-linux.c src/unix/signal.c \
  src/unix/stream.c src/unix/tcp.c src/unix/thread.c src/unix/tty.c src/unix/udp.c src/unix/linux.c; do
  [ -f "$UV_DIR/$s" ] && "$TC/zig/zig" cc -O2 -fPIC -D_GNU_SOURCE -D_POSIX_C_SOURCE=200112 \
    -I"$UV_DIR/include" -I"$UV_DIR/src" -c "$UV_DIR/$s" -o "$TC/obj/libuv/$(echo "$s" | tr / _).o"
done
ar rcs "$TC/prefix/lib/libuv.a" "$TC/obj/libuv"/*.o && ranlib "$TC/prefix/lib/libuv.a"
cp -r "$UV_DIR/include/"* "$TC/prefix/include/"
rm -rf "$TC/obj/libuv" "$TC/src/libuv.tar.gz"
```

### pkg-config files

```bash
PC="$TC/prefix/lib/pkgconfig"
cat > "$PC/libuv.pc" <<EOF
prefix=$TC/prefix
includedir=\${prefix}/include
libdir=\${prefix}/lib
Name: libuv
Version: 1.50.0
Cflags: -I\${includedir}
Libs: -L\${libdir} -luv -lpthread -ldl -lrt
Libs.private: -lpthread -ldl -lrt
EOF
```

System `libcrypto.a` needs `libzstd` and `libz`, and `node:zlib` links zlib, brotli, and zstd. If those shared libraries are installed but the development symlinks and headers are not, add them under the toolchain prefix:

```bash
INC="$TC/prefix/include"
LIB="$TC/prefix/lib"
mkdir -p "$INC/brotli"

ln -sf /usr/lib/x86_64-linux-gnu/libzstd.so.1 "$LIB/libzstd.so"
ln -sf /usr/lib/x86_64-linux-gnu/libz.so.1 "$LIB/libz.so"
ln -sf /usr/lib/x86_64-linux-gnu/libbrotlienc.so.1 "$LIB/libbrotlienc.so"
ln -sf /usr/lib/x86_64-linux-gnu/libbrotlidec.so.1 "$LIB/libbrotlidec.so"
ln -sf /usr/lib/x86_64-linux-gnu/libbrotlicommon.so.1 "$LIB/libbrotlicommon.so"

curl -fsSL https://github.com/madler/zlib/archive/refs/tags/v1.3.1.tar.gz | tar -xz -C "$TC/src" zlib-1.3.1/zlib.h zlib-1.3.1/zconf.h
cp "$TC/src/zlib-1.3.1/"*.h "$INC/" && rm -rf "$TC/src/zlib-1.3.1"

curl -fsSL https://github.com/google/brotli/archive/refs/tags/v1.1.0.tar.gz | tar -xz -C "$TC/src" brotli-1.1.0/c/include/brotli
cp -r "$TC/src/brotli-1.1.0/c/include/brotli/"* "$INC/brotli/" && rm -rf "$TC/src/brotli-1.1.0"

curl -fsSL https://github.com/facebook/zstd/archive/refs/tags/v1.5.7.tar.gz | tar -xz -C "$TC/src" zstd-1.5.7/lib/zstd.h zstd-1.5.7/lib/zstd_errors.h
cp "$TC/src/zstd-1.5.7/lib/"*.h "$INC/" && rm -rf "$TC/src/zstd-1.5.7"

cat > "$PC/openssl.pc" <<EOF
Name: OpenSSL
Version: 3.0.0
Cflags: -I/usr/include
Libs: -L/usr/lib/x86_64-linux-gnu -L$TC/prefix/lib -lssl -lcrypto
Libs.private: -lzstd -lz -ldl -pthread
EOF
cat > "$PC/libcrypto.pc" <<EOF
Name: OpenSSL-libcrypto
Version: 3.0.0
Cflags: -I/usr/include
Libs: -L/usr/lib/x86_64-linux-gnu -L$TC/prefix/lib -lcrypto
Libs.private: -lzstd -lz -ldl -pthread
EOF
cat > "$PC/zlib.pc" <<EOF
Name: zlib
Version: 1.3.1
Cflags: -I$TC/prefix/include
Libs: -L$TC/prefix/lib -lz
EOF
cat > "$PC/libzstd.pc" <<EOF
Name: libzstd
Version: 1.5.7
Cflags: -I$TC/prefix/include
Libs: -L$TC/prefix/lib -lzstd
EOF
cat > "$PC/libbrotlienc.pc" <<EOF
Name: libbrotlienc
Version: 1.1.0
Cflags: -I$TC/prefix/include
Libs: -L$TC/prefix/lib -lbrotlienc -lbrotlicommon
EOF
cat > "$PC/libbrotlidec.pc" <<EOF
Name: libbrotlidec
Version: 1.1.0
Cflags: -I$TC/prefix/include
Libs: -L$TC/prefix/lib -lbrotlidec -lbrotlicommon
EOF
```

If `pkg-config` itself is missing, install this Python shim as `$TC/bin/pkg-config`:

```bash
cat > "$TC/bin/pkg-config" <<'EOF'
#!/usr/bin/env python3
import os, sys, re

args = sys.argv[1:]
want_cflags = want_libs = want_static = want_exists = want_modversion = False
pkgs = []
for a in args:
    if a == "--cflags": want_cflags = True
    elif a == "--libs": want_libs = True
    elif a == "--static": want_static = True
    elif a == "--exists": want_exists = True
    elif a == "--modversion": want_modversion = True
    elif a.startswith("-"): pass
    else: pkgs.append(a)

search_dirs = [d for d in os.environ.get("PKG_CONFIG_PATH", "").split(":") if d]
here = os.path.dirname(os.path.realpath(__file__))
search_dirs.append(os.path.join(here, "..", "prefix", "lib", "pkgconfig"))
search_dirs += ["/usr/lib/x86_64-linux-gnu/pkgconfig", "/usr/share/pkgconfig"]

def load_pc(name):
    for d in search_dirs:
        p = os.path.join(d, f"{name}.pc")
        if os.path.isfile(p):
            vars_map, fields = {}, {}
            with open(p) as f:
                for line in f:
                    line = line.strip()
                    if not line or line.startswith("#"): continue
                    if "=" in line and (":" not in line or line.index("=") < line.index(":")):
                        k, v = line.split("=", 1)
                        vars_map[k.strip()] = v.strip()
                    elif ":" in line:
                        k, v = line.split(":", 1)
                        fields[k.strip().lower()] = v.strip()
            def expand(s):
                for _ in range(5):
                    s2 = re.sub(r"\$\{([^}]+)\}", lambda m: vars_map.get(m.group(1), m.group(0)), s)
                    if s2 == s: break
                    s = s2
                return s
            for k in list(vars_map): vars_map[k] = expand(vars_map[k])
            for k in list(fields): fields[k] = expand(fields[k])
            return fields
    return None

out = []
for pkg in pkgs:
    pc = load_pc(pkg)
    if pc is None:
        sys.stderr.write(f"Package {pkg} was not found in the pkg-config search path.\n")
        sys.exit(1)
    if want_exists:
        continue
    if want_modversion:
        out.append(pc.get("version", "0.0.0"))
        continue
    if want_cflags and pc.get("cflags"):
        out.append(pc["cflags"])
    if want_libs:
        if pc.get("libs"): out.append(pc["libs"])
        if want_static and pc.get("libs.private"): out.append(pc["libs.private"])

if not want_exists:
    print(" ".join(out))
EOF
chmod +x "$TC/bin/pkg-config"
```

Then build with the toolchain:

```bash
export PORFFOR_TOOLCHAIN="$TC"
./scripts/build-porffor-aot.sh --porffor /path/to/porffor --toolchain "$TC"
```

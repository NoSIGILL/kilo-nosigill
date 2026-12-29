#!/bin/bash
# NoSIGILL — Kilo Code CLI at the plain x86-64 (SSE2) ISA floor.
#
# Kilo Code (Kilo-Org/kilocode) is an opencode fork; its CLI (`kilo`) ships
# as `bun build --compile` standalone executables. The bun runtime is
# staged per-target from npm @oven/bun-* tarballs pinned in
# script/kilocode/bun.json — even the "-baseline" artifacts target
# Nehalem+ (upstream issue #15892: POPCNT in baseline builds), so every
# official CLI build SIGILLs on Core 2 / K10-era hardware.
#
# This job rebuilds kilo v7.11.3 with the bun-nosigill 1.4.4 (SSE2)
# runtime as the compile template, and rebuilds the embedded native
# helpers (@opentui/core 0.5.11, bun-pty 0.4.8) at the same floor.
# The @ff-labs/fff-bun AVX2 binary is NOT embedded: kilo ships a node
# fallback (packages/core/src/filesystem/fff.node.ts) and search.ts
# already degrades to the ripgrep layer when Fff.available() is false.
# The bundled bubblewrap stays as-is (musl-static, SSE-clean upstream).
#
# Gates, in order:
#   1. every helper binary is ISA-scanned against SSE2 (zero violations)
#   2. the compiled CLI's exec sections must be byte-identical to the
#      gated bun template (floor transfer proof)
#   3. the CLI runs a headless --version smoke on this host
set -euo pipefail

KILO_REF="v7.11.3"
KILO_SHA256="e588a2371a021143518dd57d221cb12592a78250b9a6f9fdc4b03613813e188e"
KILO_VERSION="7.11.3-nosigill.1"
# The Kilo CLI is built BY bun: the pinned revision is checked at
# build.ts:29 (Bun.revision must equal pin.revision from bun.json).
# bun-nosigill 1.4.4 is built from the same upstream commit, so the
# upstream revision stays valid; only the staged tarball is replaced.
KILO_BUN_REVISION="38afee6c84fcf48c0edb2466aa4b27d287a59c30"
OPENTUI_REF="v0.5.11"
OPENTUI_SHA256="5c6263fccc41d2dce7dbfde0cdf358000d44c745bbde8a44013bcfc6674c0788"
BUNPTY_SHA256="a1e09830bc87ea3af0cb024b560a0545b3e17f169d5b9e4801e04fa8a1d316f5"
ZIG_VERSION="0.16.0"
ZIG_SHA256="70e49664a74374b48b51e6f3fdfbf437f6395d42509050588bd49abe52ba3d00"

# bun-nosigill 1.4.4 — SSE2 floor rebuild of the exact upstream commit
# (filled by ci-push: asset names/sha256 of the bun-v1.4.4-nosigill.1 release)
BUN_NOSIGILL_RELEASE="${BUN_NOSIGILL_RELEASE:-bun-v1.4.4-nosigill.1}"
BUN_TARBALL_STEM="bun-1.4.4-nosigill"
BUN_LINUX_SHA256="${BUN_LINUX_SHA256:?set by workflow}"
BUN_WINDOWS_SHA256="${BUN_WINDOWS_SHA256:?set by workflow}"

WORK="${WORK:-$PWD/.nosigill}"
REPO_DIR="${REPO_DIR:-$PWD}"
mkdir -p "$WORK"
log() { printf '\033[1;34m== %s ==\033[0m\n' "$*"; }
die() { printf '\033[1;31mkilo-nosigill: %s\033[0m\n' "$*" >&2; exit 1; }
df_h() { df -h "$PWD" | tail -n 1 | awk '{print "  disk: "$3" used, "$4" free"}'; }

stage_deps() {
  log "install build dependencies"
  export DEBIAN_FRONTEND=noninteractive
  sudo apt-get update -qq >/dev/null
  sudo apt-get install -y -qq --no-install-recommends \
    build-essential curl unzip zip xz-utils git python3-pip python3-venv \
    mingw-w64 patchelf >/dev/null
  pip3 install --quiet --user --break-system-packages capstone pyelftools pefile

  log "install rust (default x86-64 target = SSE2 floor)"
  curl -fsSL https://sh.rustup.rs | sh -s -- -y --default-toolchain stable --profile minimal >/dev/null
  # shellcheck disable=SC1091
  source "$HOME/.cargo/env"
  rustc --version
  rustup target add x86_64-pc-windows-gnu

  log "install zig $ZIG_VERSION (opentui native build)"
  curl -fsSL "https://ziglang.org/download/$ZIG_VERSION/zig-x86_64-linux-$ZIG_VERSION.tar.xz" -o "$WORK/zig.tar.xz"
  echo "$ZIG_SHA256  $WORK/zig.tar.xz" | sha256sum --check --quiet || die "zig checksum mismatch"
  mkdir -p "$WORK/zig" && tar -xJf "$WORK/zig.tar.xz" -C "$WORK/zig" --strip-components=1
  "$WORK/zig/zig" version
  df_h
}

stage_bun() {
  log "fetch bun-nosigill $BUN_NOSIGILL_RELEASE (the SSE2 compile templates)"
  local base="https://github.com/NoSIGILL/bun-nosigill/releases/download/$BUN_NOSIGILL_RELEASE"
  curl -fsSL "$base/$BUN_TARBALL_STEM-linux-x64-sse2.tar.gz" -o "$WORK/bun-linux.tar.gz"
  curl -fsSL "$base/$BUN_TARBALL_STEM-windows-x64.zip" -o "$WORK/bun-windows.zip"
  echo "$BUN_LINUX_SHA256  $WORK/bun-linux.tar.gz" | sha256sum --check --quiet || die "linux bun checksum mismatch"
  echo "$BUN_WINDOWS_SHA256  $WORK/bun-windows.zip" | sha256sum --check --quiet || die "windows bun checksum mismatch"
  mkdir -p "$WORK/bun-linux" "$WORK/bun-windows"
  tar -xzf "$WORK/bun-linux.tar.gz" -C "$WORK/bun-linux"
  python3 -c "import zipfile; zipfile.ZipFile('$WORK/bun-windows.zip').extractall('$WORK/bun-windows')"
  "$WORK/bun-linux/bun" --version | grep -qx "1.4.4" || die "unexpected bun version"
  # bun --revision prints "1.4.4+<9-char sha>" — compare the 9-char prefix
  # of the required upstream pin (a full 40-char sha never appears in the
  # output, so -qx against $KILO_BUN_REVISION can never match).
  "$WORK/bun-linux/bun" --revision | grep -q "${KILO_BUN_REVISION:0:9}" \
    || die "bun-nosigill revision mismatch (expected $KILO_BUN_REVISION)"

  # Repack each runtime as an npm-style tarball identical in layout to the
  # @oven/bun-* packages (package/bin/bun[.exe]) so KiloBun.stage() accepts
  # it from its cache: the stage() function verifies tarball sha512 against
  # bun.json integrity, so bun.json is patched to OUR tarball + sha512
  # (revision stays upstream — same commit, ISA floor lowered).
  log "repack bun-nosigill runtimes as @oven-style npm tarballs"
  # the script goes to a FILE: a heredoc on a piped command binds to the
  # LAST pipeline stage (tee ate the script; python read empty stdin)
  cat > "$WORK/repack.py" <<'REPACK'
import hashlib, json, os, sys, tarfile, io
work, stem = sys.argv[1], sys.argv[2]
def make(binpath, inner, tarname):
    buf = io.BytesIO()
    with tarfile.open(fileobj=buf, mode="w:gz") as tf:
        def add(name, data, mode, isfile=True):
            ti = tarfile.TarInfo(name)
            ti.size = len(data); ti.mode = mode
            ti.mtime = 0; ti.uid = ti.gid = 0
            tf.addfile(ti, io.BytesIO(data) if isfile else None)
        add("package/package.json", json.dumps({
            "name": "bun-" + tarname.split("-nosigill")[0].replace("bun-",""),
            "version": "1.4.4",
        }).encode(), 0o644)
        with open(binpath, "rb") as f: payload = f.read()
        add("package/bin/" + inner, payload, 0o755)
    tarname_full = os.path.join(work, tarname + ".tgz")
    with open(tarname_full, "wb") as f: f.write(buf.getvalue())
    digest = hashlib.sha512(buf.getvalue()).digest()
    b64 = __import__("base64").b64encode(digest).decode()
    print(tarname_full + " sha512-" + b64)
make(os.path.join(work, "bun-linux", "bun"), "bun", "bun-linux-x64-nosigill")
make(os.path.join(work, "bun-windows", "bun.exe"), "bun.exe", "bun-windows-x64-nosigill")
REPACK
  python3 "$WORK/repack.py" "$WORK" "$BUN_TARBALL_STEM" 2>&1 | tee "$WORK/repack-digests.txt"
  df_h
}

stage_helpers() {
  log "build the embedded native helpers at the SSE2 floor"

  # @opentui/core 0.5.11: the npm prebuilts carry AVX2/SSSE3/SSE4.1 code in
  # the zig core itself (1124 non-dispatched violations at the SSE2 floor).
  # Rebuild from source: std.Target.Query.parse without a cpu_model is the
  # baseline x86_64 CPU (SSE2); libwebp SIMD stays runtime-dispatched via
  # the image-webp-sse41/avx2.c #pragma(target) shims.
  log "build @opentui/core $OPENTUI_REF native lib (linux + windows)"
  curl -fsSL "https://github.com/anomalyco/opentui/archive/refs/tags/$OPENTUI_REF.tar.gz" -o "$WORK/opentui.tar.gz"
  echo "$OPENTUI_SHA256  $WORK/opentui.tar.gz" | sha256sum --check --quiet || die "opentui source checksum mismatch"
  rm -rf "$WORK/opentui" && mkdir -p "$WORK/opentui"
  tar -xzf "$WORK/opentui.tar.gz" -C "$WORK/opentui" --strip-components=1
  # NoSIGILL: SSE2-only webp dispatch (drop sse41/avx2 shim TUs) and
  # WUFFS_CONFIG__AVOID_CPU_ARCH (portable C PNG/GIF kernels)
  patch -p1 -d "$WORK/opentui" < ${REPO_DIR}/patches/opentui-0.5.11-sse2-floor.patch \
    || die "opentui SSE2 patch failed"
  export PATH="$WORK/zig:$PATH"
  (cd "$WORK/opentui/packages/native" \
     && sh scripts/prepare-zig-deps.sh \
     && zig build -Doptimize=ReleaseFast -Dlibrary-target=x86_64-linux-gnu.2.17 \
     > "$WORK/build-opentui-linux.log" 2>&1) \
    || { tail -40 "$WORK/build-opentui-linux.log" >&2; die "linux opentui build failed"; }
  (cd "$WORK/opentui/packages/native" \
     && zig build -Doptimize=ReleaseFast -Dlibrary-target=x86_64-windows-gnu \
     > "$WORK/build-opentui-win.log" 2>&1) \
    || { tail -40 "$WORK/build-opentui-win.log" >&2; die "windows opentui build failed"; }
  opentui_linux="$WORK/opentui/packages/native/lib/x86_64-linux/libopentui.so"
  opentui_win="$WORK/opentui/packages/native/lib/x86_64-windows/opentui.dll"
  [ -f "$opentui_linux" ] || die "linux libopentui.so not produced (check build-opentui-linux.log)"
  [ -f "$opentui_win" ] || die "windows opentui.dll not produced (check build-opentui-win.log)"
  ls -la "$opentui_linux" "$opentui_win"

  # bun-pty 0.4.8: the npm prebuilt carries TZCNT (POPCNT-encoding) in 40
  # instructions. Rust's default x86_64 target is the SSE2 floor; the CLI
  # resolves the library through a compile-time require of
  # ../rust-pty/target/release/librust_pty.so (terminal.ts), so the rebuilt
  # library is pre-placed at that exact path in the staged npm package.
  log "build bun-pty 0.4.8 rust library (linux + windows cross)"
  curl -fsSL "https://github.com/sursaone/bun-pty/archive/refs/tags/v0.4.8.tar.gz" -o "$WORK/bun-pty.tar.gz"
  echo "$BUNPTY_SHA256  $WORK/bun-pty.tar.gz" | sha256sum --check --quiet || die "bun-pty source checksum mismatch"
  rm -rf "$WORK/bun-pty" && mkdir -p "$WORK/bun-pty"
  tar -xzf "$WORK/bun-pty.tar.gz" -C "$WORK/bun-pty" --strip-components=1
  # unstripped: the ISA gate needs symbol attribution
  (cd "$WORK/bun-pty/rust-pty" && sed -i 's/^strip = true/strip = false/' Cargo.toml \
     && cargo build --release --locked --target x86_64-unknown-linux-gnu \
     > "$WORK/build-bunpty-linux.log" 2>&1) \
    || { tail -40 "$WORK/build-bunpty-linux.log" >&2; die "linux bun-pty build failed"; }
  (cd "$WORK/bun-pty/rust-pty" && \
     cargo rustc --release --locked --target x86_64-pc-windows-gnu \
       -- -C link-arg=-Wl,-Map,"$WORK/bunpty-win.map" \
     > "$WORK/build-bunpty-win.log" 2>&1) \
    || { tail -40 "$WORK/build-bunpty-win.log" >&2; die "windows bun-pty build failed"; }
  cp -f "$WORK/bunpty-win.map" "$WORK/bun-pty/rust-pty/target/x86_64-pc-windows-gnu/release/rust_pty.dll.map" || true
  bunpty_linux="$WORK/bun-pty/rust-pty/target/x86_64-unknown-linux-gnu/release/librust_pty.so"
  bunpty_win="$WORK/bun-pty/rust-pty/target/x86_64-pc-windows-gnu/release/rust_pty.dll"
  ls -la "$bunpty_linux" "$bunpty_win"
  df_h
}

stage_helpers_isa_gate() {
  log "ISA gate: every helper scanned against the ${ISA_FLOOR:-sse2} floor"
  local f fail=0 failed=""
  for f in "$opentui_linux" "$opentui_win" "$bunpty_linux" "$bunpty_win"; do
    local tag
    tag=$(basename "$f")
    if python3 -u ${REPO_DIR}/tools/check_isa.py "$f" \
        --floor "${ISA_FLOOR:-sse2}" \
        --allowlist ${REPO_DIR}/allowlist/allowlist-helpers-x64.txt \
        --allow "TZCNT/LZCNT,XGETBV" --max-shown 60 \
        --json "$WORK/isa-$tag.json" \
        > "$WORK/isa-$tag.txt" 2>&1; then
      tail -4 "$WORK/isa-$tag.txt"
    else
      fail=1
      failed="$failed $tag"
      cat "$WORK/isa-$tag.txt"
    fi
  done
  [ $fail -eq 0 ] || die "ISA floor violations in:$failed (reports in .nosigill/isa-*.txt)"
  df_h
}

stage_source() {
  log "fetch kilocode $KILO_REF (pinned tarball + sha256)"
  local tgz="$WORK/kilocode-$KILO_REF.tar.gz"
  if [ ! -f "$tgz" ]; then
    curl -fsSL --retry 5 -o "$tgz.partial" \
      "https://github.com/Kilo-Org/kilocode/archive/refs/tags/$KILO_REF.tar.gz" \
      || die "kilocode source download failed"
    echo "$KILO_SHA256  $tgz.partial" | sha256sum --check --quiet \
      || die "kilocode source sha256 mismatch"
    mv "$tgz.partial" "$tgz"
  fi
  rm -rf "$WORK/src" && mkdir -p "$WORK/src"
  tar -xzf "$tgz" -C "$WORK/src" --strip-components=1 || die "extraction failed"

  log "apply the NoSIGILL patches"
  for p in ${REPO_DIR}/patches/*.patch; do
    # opentui-*.patch targets the OPENTUI source tree ($WORK/opentui, see the
    # opentui stage) — not the kilocode tree; a kilocode-tree attempt wedges
    # patch on "File to patch:" and dies
    case "$p" in *opentui*) continue ;; esac
    patch -p1 -d "$WORK/src" < "$p" || die "patch $p failed to apply"
  done
  df_h
}

stage_workspace() {
  local src="$WORK/src"
  log "bun install the workspace (with the SSE2 bun on PATH)"
  export PATH="$WORK/bun-linux:$PATH"
  bun --version
  (cd "$src" && bun install > "$WORK/bun-install.log" 2>&1) \
    || { tail -40 "$WORK/bun-install.log" >&2; die "bun install failed"; }
  tail -3 "$WORK/bun-install.log"

  log "pre-place the SSE2 bun tarballs into the KiloBun cache"
  # stage() reads /tmp/kilo-bun-<uid>/<version>/<name>.tgz; if the file is
  # present and matches the patched bun.json integrity, no download happens.
  local uid revdir
  uid=$(id -u)
  revdir=$(dirname "$(find /tmp -maxdepth 4 -type d -name "kilo-bun-$uid" 2>/dev/null | head -1)")
  local cache="/tmp/kilo-bun-$uid/1.4.4"
  mkdir -p "$cache"
  # kilo's script/kilocode/bun.ts stage() refuses a cache dir that is not
  # private to the owner (mode & 0o077 must be 0) — mkdir's default 755 dies
  chmod 700 "/tmp/kilo-bun-$uid" "$cache"
  cp "$WORK/bun-linux-x64-nosigill.tgz" "$cache/bun-linux-x64.tgz"
  cp "$WORK/bun-windows-x64-nosigill.tgz" "$cache/bun-windows-x64.tgz"
  # the 0001-patched bun.json points the download fallback at
  # file:///tmp/kilo-bun-nosigill/<name>-nosigill.tgz — populate it too
  mkdir -p /tmp/kilo-bun-nosigill
  cp "$WORK/bun-linux-x64-nosigill.tgz" /tmp/kilo-bun-nosigill/bun-linux-x64-nosigill.tgz
  cp "$WORK/bun-windows-x64-nosigill.tgz" /tmp/kilo-bun-nosigill/bun-windows-x64-nosigill.tgz
  # rewrite the integrity placeholders with the real digests (the patch
  # ships sha512-NOSIGILL-*-PLACEHOLDER; ci-build computes the digests at
  # repack time — without this stage() rejects the cache and downloads)
  lin_int=$(grep -oE "bun-linux-x64-nosigill.tgz sha512-\S+" "$WORK/repack-digests.txt" | awk '{print $2}')
  win_int=$(grep -oE "bun-windows-x64-nosigill.tgz sha512-\S+" "$WORK/repack-digests.txt" | awk '{print $2}')
  [ -n "$lin_int" ] && [ -n "$win_int" ] || die "repack digests missing from $WORK/repack-digests.txt"
  sed -i "s|sha512-NOSIGILL-LINUX-PLACEHOLDER|$lin_int|" "$src/script/kilocode/bun.json"
  sed -i "s|sha512-NOSIGILL-WINDOWS-PLACEHOLDER|$win_int|" "$src/script/kilocode/bun.json"
  grep -q "sha512-NOSIGILL.*PLACEHOLDER" "$src/script/kilocode/bun.json" \
    && die "bun.json still carries integrity placeholders"
  grep -oE '"integrity": "sha512-[^"]{0,40}' "$src/script/kilocode/bun.json"
  ls -la "$cache"

  log "pre-place the SSE2 opentui + bun-pty natives into node_modules"
  # bun-pty: the CLI embeds ../rust-pty/target/release/<lib> from the
  # installed npm package via a static require; overwrite in place.
  local bpdir="$src/node_modules/bun-pty/rust-pty/target/release"
  mkdir -p "$bpdir"
  cp "$bunpty_linux" "$bpdir/librust_pty.so"
  cp "$bunpty_win" "$bpdir/rust_pty.dll"
  # @opentui/core: build.ts installs the platform packages itself with
  # `bun install --os=* --cpu=* @opentui/core@0.5.11`; afterwards the
  # prebuilt artifacts are replaced with the SSE2 rebuilds (same path,
  # same version — bun --compile embeds whatever sits there).
  (cd "$src/packages/opencode" && \
     bun install --os="*" --cpu="*" @opentui/core@0.5.11 > "$WORK/otui-install.log" 2>&1) \
    || { tail -40 "$WORK/otui-install.log" >&2; die "opentui platform install failed"; }
  # bun 1.4.4 installs with the isolated linker — the platform packages land
  # in the store / package-local node_modules, NOT the hoisted root. Locate
  # every @opentui platform dir in the tree and overwrite its native lib.
  local found=0 odir
  while IFS= read -r odir; do
    case "$(basename "$odir")" in
      core-win32-x64) cp "$opentui_win" "$odir/opentui.dll" ;;
      *linux*)        cp "$opentui_linux" "$odir/libopentui.so" ;;
    esac
    found=1
  done < <(find "$src" -type d \( -name "core-linux-x64*" -o -name "core-win32-x64" \) -path "*@opentui*" 2>/dev/null)
  [ "$found" = 1 ] || die "no @opentui platform dirs found after install (see $WORK/otui-install.log)"
  find "$src" -type d -path "*@opentui/core-*" | head -5
  df_h
}

stage_build() {
  local src="$WORK/src"
  cd "$src/packages/opencode"
  export KILO_VERSION="$KILO_VERSION"
  export KILO_CHANNEL="nosigill"
  export KILO_SKIP_BUNDLED_BWRAP="${KILO_SKIP_BUNDLED_BWRAP:-1}"

  # windows FIRST: kilo's build.ts runs `rm -rf dist` at every invocation
  # (upstream line ~290), so each target wipes the previous one's output.
  # The linux binary is what stage_gate_and_smoke consumes — build it LAST.
  log "build the windows-x64 kilo CLI (cross; template: bun-nosigill 1.4.4 SSE2)"
  ./script/build.ts --target=windows-x64 --skip-install \
    > "$WORK/build-cli-windows.log" 2>&1 \
    || { tail -60 "$WORK/build-cli-windows.log" >&2; die "windows CLI build failed"; }
  tail -4 "$WORK/build-cli-windows.log"

  # bun 1.4.4's cross --compile picks its base template in this order
  # (StandaloneModuleGraph::target_executable): Bun.build's executablePath
  # (unreliable for non-host targets on 1.4.4) → a file named Display(
  # CompileTarget) — "bun-windows-x64-v1.4.4" — IN THE BUILD CWD → the
  # official npm @oven template. Plant OUR SSE2 windows bun under that name:
  # the compile then uses it as the base image, no official download.
  cp "$WORK/bun-windows/bun.exe" "$src/packages/opencode/bun-windows-x64-v1.4.4"

  # The cross-compile base = the npm donor (exe .text == donor .text, byte
  # for byte), and bun's injected offsets are ABSOLUTE file offsets — so the
  # overlay must stay at the donor's exact length. Our unstripped template
  # (130.9 MB) is LONGER than the donor (115.3 MB): strip the COFF symbols
  # (non-exec sections; .text untouched) and zero-pad to the donor length.
  local donor_exe="$WORK/npm-donor/bun.exe"
  if [ ! -f "$donor_exe" ]; then
    log "fetch the @oven/bun-windows-x64 npm tarball (the cross-compile base bun 1.4.4 actually uses)"
    curl -fsSL --retry 3 -o "$WORK/npm-donor.tgz" \
      "https://registry.npmjs.org/@oven/bun-windows-x64/-/bun-windows-x64-1.4.4.tgz"
    mkdir -p "$WORK/npm-donor"
    python3 -c "import tarfile; tf=tarfile.open('$WORK/npm-donor.tgz'); m=[m for m in tf.getmembers() if m.name.endswith('bin/bun.exe')][0]; open('$WORK/npm-donor/bun.exe','wb').write(tf.extractfile(m).read())"
    [ -f "$donor_exe" ] || die "npm donor bun.exe extraction failed"
    log "npm donor size: $(stat -c%s "$donor_exe")"
  fi
  local stripped="$WORK/bun-windows/bun-stripped.exe"
  cp "$WORK/bun-windows/bun.exe" "$stripped"
  strip "$stripped" || { llvm-strip "$stripped" 2>/dev/null || die "no PE-capable strip found"; }
  log "template sizes: unstripped $(stat -c%s "$WORK/bun-windows/bun.exe"), stripped $(stat -c%s "$stripped"), donor $(stat -c%s "$donor_exe")"
  python3 - "$stripped" "$donor_exe" \
    "$src/packages/opencode/dist/@kilocode/cli-windows-x64/bin/kilo.exe" <<'PYTRANS'
import struct, sys
ours_p, donor_p, exe_p = sys.argv[1:4]
ours = open(ours_p, "rb").read()
donor = open(donor_p, "rb").read()
exe = open(exe_p, "rb").read()
TRAILER = b"\n---- Bun! ----\n"

def text_size(d):
    e = struct.unpack_from("<I", d, 0x3C)[0]
    nsec = struct.unpack_from("<H", d, e + 6)[0]
    opt = struct.unpack_from("<H", d, e + 20)[0]
    so = e + 24 + opt
    for i in range(nsec):
        o = so + i * 40
        if d[o:o + 8].rstrip(b"\x00") == b".text":
            return struct.unpack_from("<I", d, o + 8)[0]
    return None

# sanity: the compiled exe base = the npm donor (same .text, byte for byte)
assert text_size(exe) == text_size(donor), \
    f"compiled exe .text {text_size(exe)} != donor .text {text_size(donor)}"
assert len(ours) <= len(donor), \
    f"stripped template {len(ours)} still exceeds the donor base {len(donor)} - cannot keep the overlay offset"
# transplant: keep the overlay at its exact absolute offset
pad = len(donor) - len(ours)
new = ours + b"\x00" * pad + exe[len(donor):]
# the injected overlay ends with the trailer + zero tail; verify it survived
tpos = new.rfind(TRAILER)
assert tpos > len(ours), "trailer lost after transplant"
assert new[tpos:tpos + len(TRAILER)] == TRAILER
# our base's own exec sections must survive the strip+pad
assert new.find(ours[:4096]) == 0
open(exe_p, "wb").write(new)
print(
    f"transplanted: stripped base {len(ours)} + {pad} zero pad = {len(ours) + pad}; "
    f"overlay {len(exe) - len(donor)} bytes at its original offset {len(donor)}"
)
PYTRANS
  # kilo's build.ts wipes dist/ per invocation — park this target's output
  # outside dist before the next build deletes it
  mkdir -p "$WORK/keep/windows-dist"
  cp -a "$src/packages/opencode/dist/." "$WORK/keep/windows-dist/"

  log "build the linux-x64 kilo CLI (template: bun-nosigill 1.4.4 SSE2)"
  ./script/build.ts --target=linux-x64 --skip-install \
    > "$WORK/build-cli-linux.log" 2>&1 \
    || { tail -60 "$WORK/build-cli-linux.log" >&2; die "linux CLI build failed"; }
  tail -4 "$WORK/build-cli-linux.log"
  mkdir -p "$WORK/keep/linux-dist"
  cp -a "$src/packages/opencode/dist/." "$WORK/keep/linux-dist/"
  ls -la dist/*/bin || true
  df_h
}

stage_gate_and_smoke() {
  local src="$WORK/src"
  cd "$src/packages/opencode"
  local lin="$src/packages/opencode/dist/@kilocode/cli-linux-x64/bin/kilo"
  local win="$src/packages/opencode/dist/@kilocode/cli-windows-x64/bin/kilo.exe"
  [ -f "$lin" ] || lin=$(find "$src/packages/opencode/dist" "$WORK/keep" -name kilo -type f 2>/dev/null | head -1)
  [ -f "$win" ] || win=$(find "$src/packages/opencode/dist" "$WORK/keep" -name "kilo.exe" -type f 2>/dev/null | head -1)
  [ -n "${lin:-}" ] && [ -f "$lin" ] || die "linux kilo binary not found"
  [ -n "${win:-}" ] && [ -f "$win" ] || die "windows kilo binary not found"

  log "floor-transfer gate: exec sections must be byte-identical to the gated template"
  python3 ${REPO_DIR}/tools/cmp_exec_sections.py "$WORK/bun-linux/bun" "$lin" \
    | tee "$WORK/cmp-linux.txt"
  python3 ${REPO_DIR}/tools/cmp_exec_sections.py "$WORK/bun-windows/bun-stripped.exe" "$win" \
    | tee "$WORK/cmp-windows.txt"

  log "smoke: linux kilo --version (headless)"
  "$lin" --version
  "$lin" --version | grep -q "nosigill" || die "version banner lost"
  df_h
}

stage_package() {
  local src="$WORK/src"
  local out="$WORK/out"
  rm -rf "$out" && mkdir -p "$out"
  local lin="$src/packages/opencode/dist/@kilocode/cli-linux-x64/bin/kilo"
  local win="$src/packages/opencode/dist/@kilocode/cli-windows-x64/bin/kilo.exe"
  [ -f "$lin" ] || lin=$(find "$src/packages/opencode/dist" "$WORK/keep" -name kilo -type f 2>/dev/null | head -1)
  [ -f "$win" ] || win=$(find "$src/packages/opencode/dist" "$WORK/keep" -name "kilo.exe" -type f 2>/dev/null | head -1)

  (cd "$(dirname "$lin")" && tar -czf "$out/kilo-$KILO_VERSION-linux-x64.tar.gz" kilo tree-sitter 2>/dev/null \
     || tar -czf "$out/kilo-$KILO_VERSION-linux-x64.tar.gz" kilo)
  (cd "$(dirname "$win")" && zip -q -r "$out/kilo-$KILO_VERSION-windows-x64.zip" "$(basename "$win")" tree-sitter 2>/dev/null \
     || zip -q "$out/kilo-$KILO_VERSION-windows-x64.zip" "$(basename "$win")")
  (cd "$out" && for f in kilo-*; do
     [ "$f" = "${f%.sha256}" ] || continue
     sha256sum "$f" > "$f.sha256"
   done)

  # the SSE2 windows natives for the native windows build job
  mkdir -p "$out/natives"
  cp "$WORK/opentui/packages/native/lib/x86_64-windows/opentui.dll" "$out/natives/" \
    || die "opentui.dll missing from the opentui build"
  cp "$WORK/bun-pty/rust-pty/target/x86_64-pc-windows-gnu/release/rust_pty.dll" "$out/natives/" \
    || die "rust_pty.dll missing from the bun-pty build"
  cp "$WORK"/isa-*.txt "$WORK"/cmp-*.txt "$out/" 2>/dev/null || true
  cp "$WORK"/build-*.log "$out/" || true
  cp "$WORK"/bun-install.log "$out/" || true
  cp ${REPO_DIR}/patches/*.patch "$out/" || true
  ls -la "$out"
  df_h
}

main() {
  stage_deps
  stage_bun
  stage_helpers
  stage_helpers_isa_gate
  stage_source
  stage_workspace
  stage_build
  stage_gate_and_smoke
  stage_package
}
main "$@"

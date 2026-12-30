#!/bin/bash
# kilo-nosigill — NATIVE windows-x64 build on a windows runner.
#
# Why not cross-compile: bun 1.4.4's cross --compile downloads the OFFICIAL
# npm template as the base image and ignores Bun.build's executablePath for
# non-host targets (the JS-API wiring lands in bun 1.5). The compiled exe
# then carries the Nehalem floor. The standalone graph is located through
# LINK-TIME metadata (the .bun PE section / ELF vaddr symbol baked into the
# base at its build), so base swapping after the fact is impossible.
# Same-host compile: target_executable() returns the RUNNING bun — ours.
set -euo pipefail

KILO_REF="${KILO_REF:-v7.11.3}"
KILO_SHA256="${KILO_SHA256:-e588a2371a021143518dd57d221cb12592a78250b9a6f9fdc4b03613813e188e}"
KILO_VERSION="${KILO_VERSION:-7.11.3-nosigill.1}"
KILO_CHANNEL="${KILO_CHANNEL:-nosigill}"
BUN_NOSIGILL_RELEASE="${BUN_NOSIGILL_RELEASE:-bun-v1.4.4-nosigill.2}"
BUN_WINDOWS_SHA256="${BUN_WINDOWS_SHA256:?set by workflow}"
BUN_LINUX_SHA256="${BUN_LINUX_SHA256:-n/a-on-windows}"

REPO="${GITHUB_WORKSPACE:-$(cd "$(dirname "$0")/.." && pwd)}"
WORK="${WORK:-$PWD/.nosigill-win}"
mkdir -p "$WORK"
log() { printf '\033[1;34m== %s ==\033[0m\n' "$*"; }
die() { printf '\033[1;31mkilo-nosigill: %s\033[0m\n' "$*" >&2; exit 1; }
df_h() { df -h . 2>/dev/null | tail -n 1 || true; }

stage_source() {
  log "fetch kilocode $KILO_REF (pinned tarball + sha256)"
  local tgz="$WORK/kilocode-$KILO_REF.tar.gz"
  curl -fsSL --retry 5 -o "$tgz" \
    "https://github.com/Kilo-Org/kilocode/archive/refs/tags/$KILO_REF.tar.gz" \
    || die "kilocode source download failed"
  echo "$KILO_SHA256  $tgz" | sha256sum --check --quiet || die "kilocode source sha256 mismatch"
  rm -rf "$WORK/src" && mkdir -p "$WORK/src"
  tar -xzf "$tgz" -C "$WORK/src" --strip-components=1

  log "apply the NoSIGILL patches"
  cd "$WORK/src"
  git init -q . 2>/dev/null || true
  for p in "$REPO"/patches/*.patch; do
    case "$p" in *opentui*) continue ;; esac
    patch -p1 --forward < "$p" || patch -p1 < "$p" || die "patch $p failed to apply"
  done

  # bun.json: point the windows tarball at our npm-layout repack (staged in
  # stage_bun below) and carry its real sha512 integrity.
  log "rewrite script/kilocode/bun.json integrity placeholders"
  python3 - "$WORK" <<'PYJSON'
import sys
work = sys.argv[1]
import json
p = work + "/src/script/kilocode/bun.json"
d = json.load(open(p, encoding="utf-8"))
item = d["artifacts"]["windows-x64"]
assert item["name"] == "bun-windows-x64"
item["tarball"] = "file:///" + work.replace("\\", "/") + "/bun-windows-x64-nosigill.tgz"
open(p, "w", encoding="utf-8").write(json.dumps(d, indent=2))
print("windows-x64 tarball ->", item["tarball"])
PYJSON
  df_h
}

stage_bun() {
  # The template is PINNED to the exact bun.exe that passed the native kilo
  # smoke (the bun-nosigill.1-era binary; sha 26315579 over the tgz). The
  # later bun-nosigill rebuilds hang this exact smoke on the runner for
  # reasons not yet isolated — pin until diagnosed.
  log "fetch the pinned SSE2 windows bun template (bun-v1.4.4-nosigill.1 assets)"
  local tgz="$WORK/bun-windows-x64-template.tgz"
  curl -fsSL --retry 5 -o "$tgz" \
    "https://github.com/NoSIGILL/bun-nosigill/releases/download/bun-v1.4.4-nosigill.1/bun-windows-x64-template.tgz" \
    || die "template download failed"
  echo "26315579d9d8fb517f8fe0e148372f2a555d0f8f59864762bc0d993181d2fb05  $tgz" | sha256sum --check --quiet \
    || die "template checksum mismatch"
  mkdir -p "$WORK/bun-win"
  tar -xzf "$tgz" -C "$WORK/bun-win"
  BUN_EXE="$WORK/bun-win/bun.exe"
  [ -f "$BUN_EXE" ] || die "bun.exe not found in the template"
  export PATH="$(dirname "$BUN_EXE"):$PATH"
  "$BUN_EXE" --version | grep -qx "1.4.4" || die "unexpected bun version"

  log "repack bun.exe as an npm-layout tgz (KiloBun stage cache format)"
  python3 - "$WORK" "$BUN_EXE" <<'PYREPACK'
import hashlib, io, json, os, sys, tarfile
work, bun_exe = sys.argv[1], sys.argv[2]
buf = io.BytesIO()
with tarfile.open(fileobj=buf, mode="w:gz") as tf:
    ti = tarfile.TarInfo("package/package.json")
    meta = json.dumps({"name": "bun-windows-x64", "version": "1.4.4"}).encode()
    ti.size = len(meta); ti.mode = 0o644; ti.mtime = 0; ti.uid = ti.gid = 0
    tf.addfile(ti, io.BytesIO(meta))
    ti = tarfile.TarInfo("package/bin/bun.exe")
    data = open(bun_exe, "rb").read()
    ti.size = len(data); ti.mode = 0o755; ti.mtime = 0; ti.uid = ti.gid = 0
    tf.addfile(ti, io.BytesIO(data))
out = os.path.join(work, "bun-windows-x64-nosigill.tgz")
open(out, "wb").write(buf.getvalue())
digest = hashlib.sha512(buf.getvalue()).digest()
b64 = __import__("base64").b64encode(digest).decode()
open(os.path.join(work, "integrity.txt"), "w").write("sha512-" + b64)
print("repacked:", out, len(buf.getvalue()), "bytes; sha512-", b64[:24] + "...")
PYREPACK

  log "rewrite bun.json integrity with our tarball digest"
  python3 - "$WORK" <<'PYINT'
import json, sys
work = sys.argv[1]
integrity = open(work + "/integrity.txt").read().strip()
p = work + "/src/script/kilocode/bun.json"
d = json.load(open(p, encoding="utf-8"))
d["artifacts"]["windows-x64"]["integrity"] = integrity
open(p, "w", encoding="utf-8").write(json.dumps(d, indent=2))
print("integrity ->", integrity[:40] + "...")
PYINT

  log "pre-place the KiloBun stage cache (no download at build time)"
  # stage() computes %TEMP%/kilo-bun-0/1.4.4/bun-windows-x64.tgz on windows
  # (uid is undefined there, so the privacy check is isDirectory-only).
  mkdir -p "$TEMP/kilo-bun-0/1.4.4"
  cp "$WORK/bun-windows-x64-nosigill.tgz" "$TEMP/kilo-bun-0/1.4.4/bun-windows-x64.tgz"
  ls -la "$TEMP/kilo-bun-0/1.4.4"
  df_h
}

stage_natives() {
  log "stage the SSE2 windows natives from the linux build artifact"
  # $NATIVES_DIR points at the unpacked kilo-natives artifact (uploaded by
  # the linux job): opentui.dll + rust_pty.dll, both built at the SSE2 floor.
  [ -d "${NATIVES_DIR:-}" ] || die "NATIVES_DIR is not set"
  ls -la "$NATIVES_DIR"
}

stage_workspace() {
  local src="$WORK/src"
  cd "$src"
  log "bun install the workspace (with the SSE2 windows bun)"
  bun install 2>&1 | tail -3 || die "bun install failed"
}

stage_build() {
  local src="$WORK/src"
  cd "$src/packages/opencode"
  export KILO_VERSION="$KILO_VERSION"
  export KILO_CHANNEL="$KILO_CHANNEL"
  log "build the windows-x64 kilo CLI (native windows host; template: bun-nosigill 1.4.4 SSE2)"
  ./script/build.ts --target=windows-x64 --skip-install \
    > "$WORK/build-cli-windows.log" 2>&1 \
    || { tail -60 "$WORK/build-cli-windows.log" >&2; die "windows CLI build failed"; }
  tail -4 "$WORK/build-cli-windows.log"

  local out="$src/packages/opencode/dist/@kilocode/cli-windows-x64/bin"
  [ -f "$out/kilo.exe" ] || die "kilo.exe not found after the build"

  log "floor-transfer gate: exec sections must be byte-identical to the template"
  python3 "$REPO/tools/cmp_exec_sections.py" "$BUN_EXE" "$out/kilo.exe" \
    | tee "$WORK/cmp-windows.txt"

  log "smoke: kilo.exe --version (native)"
  # kilo phones home at startup (models fetch, project config) and hangs on
  # the runner's restricted network — mirror build.ts's smokeEnv(): isolated
  # XDG dirs + KILO_DISABLE_MODELS_FETCH + a stub config/key. The file
  # redirect avoids the console/pipe hangs bun 1.4.4 has on windows runners.
  # kilo phones home at startup (models fetch, project config) and hangs on
  # the runner's restricted network — mirror build.ts's smokeEnv for EVERY
  # invocation (an env prefix on one call and not the other still hangs:
  # the bare --version fetches models too)
  local smoke_root="$WORK/smoke-root"
  rm -rf "$smoke_root" && mkdir -p "$smoke_root/data" "$smoke_root/cache" "$smoke_root/config" "$smoke_root/state"
  export XDG_DATA_HOME="$smoke_root/data"
  export XDG_CACHE_HOME="$smoke_root/cache"
  export XDG_CONFIG_HOME="$smoke_root/config"
  export XDG_STATE_HOME="$smoke_root/state"
  export KILO_DISABLE_MODELS_FETCH=1
  export KILO_DISABLE_PROJECT_CONFIG=1
  export KILO_CONFIG_CONTENT='{"enabled_providers":["anthropic"]}'
  export ANTHROPIC_API_KEY=dummy
  # </dev/null: kilo --version probes stdin on startup (Git Bash attaches the
  # runner console) and blocks forever waiting for input — every native smoke
  # hung 60 min on exactly this; build.ts's own smoke passes because Bun's
  # $ shell runs the child with a non-interactive stdin
  "$out/kilo.exe" --version </dev/null > "$WORK/version.txt" 2>&1 || die "kilo.exe --version failed"
  cat "$WORK/version.txt"
  "$out/kilo.exe" --pure models anthropic </dev/null > "$WORK/models.txt" 2>&1 || die "kilo.exe models smoke failed"
  grep -q "anthropic/" "$WORK/models.txt" || { cat "$WORK/models.txt"; die "models snapshot smoke failed"; }
  head -3 "$WORK/models.txt"
  grep -q "nosigill" "$WORK/version.txt" || die "version banner lost"

  local bindir="$src/packages/opencode/dist/@kilocode/cli-windows-x64/bin"
  local pkg="$WORK/out"
  mkdir -p "$pkg"
  # zip the BIN TREE (kilo.exe + tree-sitter + console); the zip lands in
  # $pkg, OUTSIDE the walked tree - zipping a tree that contains the zip
  # file hangs in an infinite self-append loop (the packaging timeout)
  python3 - "$pkg/kilo-$KILO_VERSION-windows-x64.zip" "$bindir" <<'PYZIP'
import os, sys, zipfile
zip_path, src_dir = sys.argv[1], sys.argv[2]
with zipfile.ZipFile(zip_path, "w", zipfile.ZIP_DEFLATED) as z:
    for root, dirs, files in os.walk(src_dir):
        for f in files:
            full = os.path.join(root, f)
            z.write(full, os.path.relpath(full, src_dir))
print("zipped", len(zipfile.ZipFile(zip_path).namelist()), "files")
PYZIP
  (cd "$pkg" && sha256sum "kilo-$KILO_VERSION-windows-x64.zip" > "kilo-$KILO_VERSION-windows-x64.zip.sha256")
  cp "$WORK/cmp-windows.txt" "$pkg/" 2>/dev/null || true
  cp "$WORK/build-cli-windows.log" "$pkg/" 2>/dev/null || true
  ls -la "$pkg"
}

stage_source
stage_bun
stage_natives
stage_workspace
stage_build

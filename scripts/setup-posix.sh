#!/usr/bin/env bash
# setup-posix.sh — resolve and install the Android NDK (Linux/macOS + resolve for Windows).
#
# Usage:
#   setup-posix.sh resolve   # env: INPUT_VERSION
#                            # emits ndk-version, ndk-name, url, shasum via $GITHUB_OUTPUT
#   setup-posix.sh install   # env: DOWNLOAD_URL, EXPECTED_SHA1
#                            # extracts to $RUNNER_TOOL_CACHE/setup-ndk/<version> and prepends
#                            # toolchains/llvm/prebuilt/<host>/bin to $GITHUB_PATH
#   setup-posix.sh finalize  # env: INPUT_VERSION
#                            # emits ndk-root via $GITHUB_OUTPUT and sets
#                            # ANDROID_NDK_HOME / ANDROID_NDK_ROOT in $GITHUB_ENV
#
# Downloads come from Google's official Android repository manifest
# (repository2-3.xml) — the same manifest sdkmanager uses. Every NDK release
# ships per-host .zip archives with SHA-1 checksums and a <host-os> tag.

set -euo pipefail

MANIFEST_URL="${MANIFEST_URL:-https://dl.google.com/android/repository/repository2-3.xml}"
REPO_BASE="${REPO_BASE:-https://dl.google.com/android/repository}"

python() {
    if command -v python3 >/dev/null 2>&1; then
        python3 "$@"
    else
        python "$@"
    fi
}

platform_key() {
    local os arch
    case "${RUNNER_OS:-$(uname -s)}" in
        Linux) os="linux" ;;
        macOS|Darwin) os="macosx" ;;
        Windows) os="windows" ;;
        *) echo "setup-ndk: unsupported OS: ${RUNNER_OS:-$(uname -s)}" >&2; exit 1 ;;
    esac
    case "${RUNNER_ARCH:-$(uname -m)}" in
        X64|x86_64|amd64) arch="x86_64" ;;
        ARM64|aarch64|arm64) arch="aarch64" ;;
        X86|x86) arch="x86_64" ;;
        ARM|arm) arch="aarch64" ;;
        *) echo "setup-ndk: unsupported arch: ${RUNNER_ARCH:-$(uname -m)}" >&2; exit 1 ;;
    esac
    echo "${os}|${arch}"
}

fetch_manifest() {
    local tmp
    tmp="$(mktemp)"
    curl -fsSL --retry 3 --retry-delay 2 "$MANIFEST_URL" -o "$tmp"
    echo "$tmp"
}

emit() { # name value
    if [ -n "${GITHUB_OUTPUT:-}" ]; then
        echo "$1=$2" >> "$GITHUB_OUTPUT"
    else
        echo "$1=$2"
    fi
}

resolve() {
    local platform hostos arch
    platform="$(platform_key)"
    hostos="${platform%%|*}"
    arch="${platform##*|}"
    local manifest
    manifest="$(fetch_manifest)"
    # Resolves the requested version and prints: version<TAB>legacy<TAB>url<TAB>sha1
    local info
    info="$(INPUT_VERSION="$INPUT_VERSION" hostos="$hostos" arch="$arch" python - "$manifest" <<'PYEOF'
import os, re, sys

manifest_path = sys.argv[1]
requested = os.environ["INPUT_VERSION"] or "latest"
hostos = os.environ["hostos"]
arch = os.environ.get("arch", "").strip().lower()
_aliases = {"x64": "x86_64", "amd64": "x86_64", "x86_32": "x86", "arm64": "aarch64", "arm": "aarch64"}
arch = _aliases.get(arch, arch)
if not arch:
    sys.exit("setup-ndk: unable to determine host architecture")

with open(manifest_path, encoding="utf-8", errors="replace") as f:
    xml = f.read()

# <remotePackage path="ndk;X.Y.Z"> ... <archives><archive><complete>
#   <checksum type="sha1">..</checksum><url>android-ndk-rXX-<os>.zip</url>
# </complete><host-os>linux|macosx|windows</host-os></archive>...</archives>
packages = []
for m in re.finditer(r'<remotePackage path="ndk;([^"]+)"[^>]*>(.*?)</remotePackage>', xml, re.S):
    version = m.group(1)
    body = m.group(2)
    legacy = version
    archives = []
    for a in re.finditer(r'<archive>(.*?)</archive>', body, re.S):
        ab = a.group(1)
        u = re.search(r'<url>([^<]+)</url>', ab)
        c = re.search(r'<checksum type="sha1">([^<]+)</checksum>', ab)
        h = re.search(r'<host-os>([^<]+)</host-os>', ab)
        if not (u and c and h):
            continue
        url = u.group(1)
        nm = re.match(r"android-ndk-([a-z0-9-]+?)(?:-(?:darwin|linux|windows)(?:-(?:x86_64|aarch64))?)?\.zip$", url)
        if nm and nm.group(1).startswith("r"):
            legacy = nm.group(1)
        ha = re.search(r'<host-arch>([^<]+)</host-arch>', ab)
        if ha:
            hv = ha.group(1).strip().lower()
            if hv in ("aarch64", "arm64", "arm"):
                aarch = "aarch64"
            elif hv in ("x64", "x86_64", "amd64"):
                aarch = "x86_64"
            elif hv in ("x86", "x86_32"):
                aarch = "x86"
            else:
                aarch = hv
        elif "aarch64" in url:
            aarch = "aarch64"
        elif "x86_64" in url:
            aarch = "x86_64"
        elif "x86" in url:
            aarch = "x86"
        else:
            aarch = None
        archives.append((h.group(1), aarch, url, c.group(1)))
    if archives:
        packages.append((version, legacy, archives))

def key(p):
    return tuple(int(x) for x in p[0].split("."))

def is_prerelease(p):
    return "beta" in p[1] or "rc" in p[1]

stable = [p for p in packages if not is_prerelease(p)]

if requested == "latest":
    match = max(stable, key=key)
elif re.fullmatch(r"\d+\.\d+\.\d+", requested):
    exact = [p for p in packages if p[0] == requested]
    if not exact:
        sys.exit(f"setup-ndk: version '{requested}' not found in manifest")
    match = exact[0]
elif re.fullmatch(r"\d+", requested):  # numeric line: "28" -> newest stable 28.x
    line = [p for p in stable if p[0].startswith(requested + ".")]
    if not line:
        sys.exit(f"setup-ndk: no stable NDK on line '{requested}' (available: {', '.join(sorted({p[0].split('.')[0] for p in stable}))})")
    match = max(line, key=key)
elif re.fullmatch(r"r\d+", requested):  # legacy line: "r27" -> newest stable r27x
    line = [p for p in stable if p[1].startswith(requested)]
    if not line:
        sys.exit(f"setup-ndk: no stable NDK on line '{requested}' (available: {', '.join(sorted({p[1] for p in stable}))})")
    match = max(line, key=key)
elif re.fullmatch(r"r\d+[a-z]+", requested):  # legacy exact: "r27c"
    exact = [p for p in packages if p[1] == requested]
    if not exact:
        sys.exit(f"setup-ndk: NDK '{requested}' not found in manifest")
    match = exact[0]
else:
    sys.exit(f"setup-ndk: unsupported version request '{requested}' (use latest, X.Y.Z, X, rXX, rXXc)")

entry = match[1] if match[1].startswith("r") else match[0]
candidates = [a for a in match[2] if a[0] == hostos]
if not candidates:
    avail = ", ".join(sorted({a[0] for a in match[2]}))
    sys.exit(f"setup-ndk: NDK {match[0]} has no archive for host-os '{hostos}' (available: {avail})")
# Only exact host-arch matches or universal (arch-less) archives are
# acceptable. An explicit non-matching architecture is never selected.
compatible = []
for a in candidates:
    aa = a[1]
    if aa is not None and aa != arch:
        continue
    if aa == arch:
        compatible.append((2, a))
    elif aa is None:
        compatible.append((1, a))
if not compatible:
    avail = ", ".join(sorted({a[1] or "?" for a in candidates}))
    sys.exit(f"setup-ndk: NDK {match[0]} has no archive compatible with arch '{arch or 'unknown'}' (available: {avail})")
best = max(compatible, key=lambda x: x[0])[1]
url, sha1 = best[2], best[3]
print(f"{match[0]}\t{entry}\t{url}\t{sha1}")
PYEOF
)"
    rm -f "$manifest"

    local version name url shasum
    version="$(printf '%s\n' "$info" | cut -f1)"
    name="$(printf '%s\n' "$info" | cut -f2)"
    url="$(printf '%s\n' "$info" | cut -f3)"
    shasum="$(printf '%s\n' "$info" | cut -f4)"
    if [ -z "$version" ] || [ -z "$url" ] || [ -z "$shasum" ]; then
        echo "setup-ndk: failed to resolve NDK for host '$hostos'" >&2
        exit 1
    fi
    emit "ndk-version" "$version"
    emit "ndk-name" "$name"
    emit "url" "$REPO_BASE/$url"
    emit "shasum" "$shasum"
    echo "setup-ndk: resolved $name (${version}) for '$hostos'"
    echo "setup-ndk: $url"
}

verify_sha1() { # file expected
    local actual
    if command -v sha1sum >/dev/null 2>&1; then
        actual="$(sha1sum "$1" | awk '{print $1}')"
    else
        actual="$(shasum -a 1 "$1" | awk '{print $1}')"
    fi
    actual="$(printf '%s' "$actual" | tr '[:upper:]' '[:lower:]')"
    expected="$(printf '%s' "$2" | tr '[:upper:]' '[:lower:]')"
    if [ "$actual" != "$expected" ]; then
        echo "setup-ndk: SHA-1 mismatch for $1" >&2
        echo "  expected: $expected" >&2
        echo "  actual:   $actual" >&2
        exit 1
    fi
}

install() {
    local tool_cache="${RUNNER_TOOL_CACHE:?RUNNER_TOOL_CACHE is required}"
    local version="${NDK_VERSION:?NDK_VERSION is required}"
    local arch
    arch="$(platform_key | cut -d'|' -f2)"
    if [ -z "$arch" ]; then
        echo "setup-ndk: unable to determine host architecture" >&2
        exit 1
    fi
    local install_dir="$tool_cache/setup-ndk/$version"
    local dest="$install_dir/android-ndk"

    # Cache hit: a previous run (or restore) already populated the install dir.
    # Skip the ~1 GB download and just re-export the toolchain onto PATH.
    if [ -d "$dest" ]; then
        local prebuilt="$dest/toolchains/llvm/prebuilt"
        if [ -d "$prebuilt" ]; then
            local host_dir bin_dir
            host_dir="$(find_prebuilt "$prebuilt" 2>/dev/null)" || host_dir=""
            if [ -n "$host_dir" ]; then
                bin_dir="$prebuilt/$host_dir/bin"
                if [ -x "$bin_dir/clang" ] && [ -x "$bin_dir/llvm-symbolizer" ] && { [ -x "$bin_dir/lld" ] || [ -x "$bin_dir/ld.lld" ]; }; then
                    echo "$bin_dir" >> "$GITHUB_PATH"
                    echo "setup-ndk: restored from cache at $dest"
                    echo "setup-ndk: llvm toolchain: $bin_dir"
                    return 0
                fi
            fi
        fi
    fi

    # Global var: the EXIT trap must reference it after the function's
    # locals (incl. tmp) have gone out of scope.
    SETUP_NDK_TMP="$(mktemp -d)"
    trap 'rm -rf "$SETUP_NDK_TMP"' EXIT

    local archive="$SETUP_NDK_TMP/ndk-archive"
    echo "setup-ndk: downloading $DOWNLOAD_URL"
    curl -fsSL --retry 3 --retry-delay 2 -o "$archive" "$DOWNLOAD_URL"

    verify_sha1 "$archive" "$EXPECTED_SHA1"

    (cd "$SETUP_NDK_TMP" && unzip -q "$archive")

    local ndk_dir
    ndk_dir="$(find "$SETUP_NDK_TMP" -maxdepth 1 -type d -name 'android-ndk-*' | head -n 1)"
    if [ -z "$ndk_dir" ]; then
        echo "setup-ndk: extracted archive contains no 'android-ndk-*' directory" >&2
        exit 1
    fi

    mkdir -p "$install_dir"
    rm -rf "$dest"  # avoid nesting into a stale install
    mv "$ndk_dir" "$dest"

    local host_dir2 bin_dir2
    host_dir2="$(find_prebuilt "$dest/toolchains/llvm/prebuilt")"
    bin_dir2="$dest/toolchains/llvm/prebuilt/$host_dir2/bin"
    if [ ! -x "$bin_dir2/clang" ] || [ ! -x "$bin_dir2/llvm-symbolizer" ] || { [ ! -x "$bin_dir2/lld" ] && [ ! -x "$bin_dir2/ld.lld" ]; }; then
        echo "setup-ndk: llvm toolchain binaries not found under $dest/toolchains/llvm/prebuilt" >&2
        exit 1
    fi
    echo "$bin_dir2" >> "$GITHUB_PATH"
    echo "setup-ndk: installed to $dest"
    echo "setup-ndk: llvm toolchain: $bin_dir2"
}

# Prefer the host-native prebuilt directory; fall back to the first one
# present (e.g. windows-arm64 runners only ship windows-x86_64).
find_prebuilt() { # prebuilt_root
    local os arch dir
    case "${RUNNER_OS:-$(uname -s)}" in
        Linux) os="linux" ;;
        macOS|Darwin) os="darwin" ;;
        Windows) os="windows" ;;
    esac
    case "${RUNNER_ARCH:-$(uname -m)}" in
        X64|x86_64|amd64) arch="x86_64" ;;
        ARM64|aarch64|arm64) arch="aarch64" ;;
        X86|x86) arch="x86_64" ;;
        ARM|arm) arch="aarch64" ;;
    esac
    local candidate="${os}-${arch}"
    if [ -d "$1/$candidate" ]; then
        echo "$candidate"
        return 0
    fi
    dir="$(find "$1" -maxdepth 1 -mindepth 1 -type d | head -n 1)"
    if [ -z "$dir" ]; then
        echo "setup-ndk: no prebuilt toolchain directory under $1" >&2
        exit 1
    fi
    echo "$(basename "$dir")"
}

finalize() {
    local tool_cache="${RUNNER_TOOL_CACHE:?RUNNER_TOOL_CACHE is required}"
    local version="${NDK_VERSION:?NDK_VERSION is required}"
    local root="$tool_cache/setup-ndk/$version/android-ndk"
    if [ ! -d "$root" ]; then
        echo "setup-ndk: NDK not found at $root (run install first)" >&2
        exit 1
    fi
    emit "ndk-root" "$root"
    if [ -n "${GITHUB_ENV:-}" ]; then
        echo "ANDROID_NDK_HOME=$root" >> "$GITHUB_ENV"
        echo "ANDROID_NDK_ROOT=$root" >> "$GITHUB_ENV"
    fi
    echo "setup-ndk: ANDROID_NDK_HOME=$root"
}

mode="${1:-}"
case "$mode" in
    resolve) resolve ;;
    install) install ;;
    finalize) finalize ;;
    *) echo "usage: $0 <resolve|install|finalize>" >&2; exit 2 ;;
esac
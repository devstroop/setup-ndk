# Setup Android NDK

GitHub Action that installs a pinned Android NDK from Google's official
repository manifest (`repository2-3.xml` — the same manifest `sdkmanager`
uses), SHA-1 verified, and exports `ANDROID_NDK_HOME` / `ANDROID_NDK_ROOT`.
The NDK's llvm prebuilt toolchain (`clang`, `lld`, `llvm-symbolizer`, ...) is
prepended to `PATH` for the rest of the job.

Pure bash + Python + PowerShell — no Node runtime, no third-party actions for
the setup itself (only `actions/cache` for the toolchain).

## Inputs

| Input       | Default  | Description |
|-------------|----------|-------------|
| `version`   | `latest` | `latest` (newest stable), an exact release (`27.2.12479018` or `r27c`), or a major line (`28` / `r27` — newest stable on that line). Beta / release-candidate builds are excluded from `latest` and line requests; exact requests can still match them |
| `use-cache` | `true`   | Cache the NDK (~1 GB) between runs, keyed by the exact resolved version |
| `cache-key` | ``       | Extra cache key component (recommend `${{ matrix.name }}` in matrices) |

## Outputs

| Output       | Description |
|--------------|-------------|
| `ndk-version` | Resolved version (e.g. `28.2.13676358`) |
| `ndk-root`    | NDK root (contains `toolchains/`, `ndk-build`, `source.properties`) |
| `cache-hit`   | `"true"` when the toolchain was restored from cache |

The action also exports `ANDROID_NDK_HOME` and `ANDROID_NDK_ROOT` (both point
at the same directory) in `GITHUB_ENV`, and prepends the llvm prebuilt `bin`
directory (e.g. `toolchains/llvm/prebuilt/darwin-aarch64/bin`) to `PATH`.

## Usage

```yaml
- uses: devstroop/setup-ndk@v1
  with:
    version: '27.2.12479018'   # or 'latest', 'r27c', 'r27', '28'
    cache-key: macos-arm64     # recommended in matrices

- run: $ANDROID_NDK_HOME/ndk-build APP_ABI=arm64-v8a,x86_64
```

Version semantics (mirrors `setup-zig` / `setup-flutter` / `setup-openssl`):

- `latest` — newest stable release from the manifest
- `28.2.13676358` — exact release (stable preferred, beta/rc allowed)
- `r27c` — exact legacy release name
- `28` / `r27` — newest stable release on that major line (`28.2.13676358` /
  `r27d`)

Resolution and the per-host archive are taken from the same manifest Google
publishes for `sdkmanager`, so `setup-ndk` and `sdkmanager "ndk;X.Y.Z"` stay
in sync automatically.

## Caching

Keyed by exact resolved version and host:
`setup-ndk-${{ runner.os }}-${{ runner.arch }}-<version>-<cache-key>`.

No `restore-keys` fallback is used: restoring a different NDK version than
the one requested would silently break the version assertion and env-var
exports. Cache misses add a few minutes (archive is ~1 GB); subsequent runs
with the same version restore instantly.

## Notes

- All host archives are `.zip`; checksums are **SHA-1** (as published by
  Google's manifest). The action aborts on mismatch — do not bypass.
- Old NDK lines (r16–r22) ship per-arch host archives (e.g.
  `android-ndk-r16b-darwin-x86_64.zip`); the resolver handles both layouts.
- Windows uses `scripts/setup-windows.ps1` for install; version resolution
  still runs in Git Bash, so behavior is identical across OSes.
- No license-acceptance step is needed: direct manifest downloads (the same
  archives `sdkmanager` fetches) are public.
- Self-tests live in `.github/workflows/test.yml` (latest / exact / line /
  legacy resolution, env vars, cache reuse, cross-compile smoke test).
# Changelog

All notable changes to this project are documented in this file, following
[Keep a Changelog](https://keepachangelog.com/) and pre-1.0 [SemVer](https://semver.org/).

## [Unreleased]

### Added

- Initial release: composite action `devstroop/setup-ndk`.
- Version resolution from Google's official `repository2-3.xml` manifest:
  `latest`, exact numeric (`27.2.12479018`), exact legacy (`r27c`), and major
  lines (`28` / `r27`); beta and release candidates excluded from `latest` /
  line requests.
- Per-host archive selection (`linux` / `macosx` / `windows`) covering both
  modern (`-darwin.zip`) and legacy per-arch (`-darwin-x86_64.zip`) layouts.
- SHA-1 verification of every download against the manifest checksum.
- Install to `$RUNNER_TOOL_CACHE/setup-ndk/<version>/android-ndk`; exports
  `ANDROID_NDK_HOME` / `ANDROID_NDK_ROOT` and prepends the llvm prebuilt
  `bin` directory to `PATH`.
- Toolchain caching via `actions/cache`, keyed by exact resolved version and
  host, with no `restore-keys` fallback.
- Self-test workflow on six GitHub-hosted runners
  (macOS/Linux/Windows × arm64/x64) with pinned, `latest`, and line versions
  plus an `arm64-v8a`/`x86_64` cross-compile smoke test.
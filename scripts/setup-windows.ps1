# setup-windows.ps1 — install the Android NDK on Windows.
#
# Expects env: DOWNLOAD_URL, EXPECTED_SHA1, NDK_VERSION, RUNNER_TOOL_CACHE,
# GITHUB_PATH. Resolution (version selection) happens in Git Bash via
# setup-posix.sh resolve, so behavior is identical across OSes. This script
# downloads the .zip, verifies the SHA-1, extracts it under
# $RUNNER_TOOL_CACHE\setup-ndk\<version> and prepends the llvm prebuilt bin
# directory to $GITHUB_PATH.

$ErrorActionPreference = "Stop"

$url = $env:DOWNLOAD_URL
$expected = $env:EXPECTED_SHA1
$version = $env:NDK_VERSION
$toolCache = $env:RUNNER_TOOL_CACHE
if (-not $toolCache) { throw "RUNNER_TOOL_CACHE is required" }
if (-not $version) { throw "NDK_VERSION is required" }
$gitHubPath = $env:GITHUB_PATH
if (-not $gitHubPath) { throw "GITHUB_PATH is required" }

$installDir = Join-Path $toolCache "setup-ndk\$version"
$dest = Join-Path $installDir "android-ndk"

# Cache hit: skip the download if a valid install already exists.
if (Test-Path $dest) {
    $prebuilt = Join-Path $dest "toolchains\llvm\prebuilt"
    if (Test-Path $prebuilt) {
        $hostDir = $null
        $candidates = @("windows-x86_64", "windows-aarch64")
        if ($env:RUNNER_ARCH -match "ARM" -or $env:PROCESSOR_ARCHITECTURE -match "ARM") {
            $candidates = @("windows-aarch64", "windows-x86_64")
        }
        foreach ($c in $candidates) {
            if (Test-Path (Join-Path $prebuilt $c)) { $hostDir = $c; break }
        }
        if (-not $hostDir) {
            $d = Get-ChildItem -Path $prebuilt -Directory | Select-Object -First 1
            if ($d) { $hostDir = $d.Name }
        }
        if ($hostDir) {
            $binDir = Join-Path $prebuilt "$hostDir\bin"
            if ((Test-Path (Join-Path $binDir "llvm-symbolizer.exe")) -and (Test-Path (Join-Path $binDir "clang.exe")) -and ((Test-Path (Join-Path $binDir "lld.exe")) -or (Test-Path (Join-Path $binDir "ld.lld.exe")))) {
                Add-Content -Path $gitHubPath -Value $binDir
                Write-Host "setup-ndk: restored from cache at $dest"
                Write-Host "setup-ndk: llvm toolchain: $binDir"
                return
            }
        }
    }
}

$tmp = Join-Path $env:RUNNER_TEMP "setup-ndk-$([System.Guid]::NewGuid().ToString('N'))"
New-Item -ItemType Directory -Path $tmp -Force | Out-Null
try {
    $archive = Join-Path $tmp "ndk-archive.zip"

    Write-Host "setup-ndk: downloading $url"
    $attempts = 3
    for ($i = 1; $i -le $attempts; $i++) {
        try {
            Invoke-WebRequest -Uri $url -OutFile $archive -UseBasicParsing
            break
        } catch {
            if ($i -eq $attempts) { throw }
            Write-Host "setup-ndk: download attempt $i failed, retrying..."
            Start-Sleep -Seconds 2
        }
    }

    $actual = (Get-FileHash -Path $archive -Algorithm SHA1).Hash.ToLower()
    $expectedNorm = $expected.ToLower()
    if ($actual -ne $expectedNorm) {
        throw "SHA-1 mismatch for $archive`n  expected: $expectedNorm`n  actual:   $actual"
    }

    # tar.exe (bsdtar) on Windows handles .zip and long paths reliably.
    Push-Location $tmp
    try {
        tar.exe -xf $archive
        if ($LASTEXITCODE -ne 0) { throw "tar extraction failed with exit code $LASTEXITCODE" }
    } finally {
        Pop-Location
    }

    $ndkDir = Get-ChildItem -Path $tmp -Directory -Filter "android-ndk-*" | Select-Object -First 1
    if (-not $ndkDir) {
        throw "extracted archive contains no 'android-ndk-*' directory"
    }

    New-Item -ItemType Directory -Path $installDir -Force | Out-Null
    $dest = Join-Path $installDir "android-ndk"
    if (Test-Path $dest) { Remove-Item -Recurse -Force $dest }
    Move-Item -Path $ndkDir.FullName -Destination $dest

    $prebuilt = Join-Path $dest "toolchains\llvm\prebuilt"
    $hostDir = "windows-x86_64"
    if (-not (Test-Path (Join-Path $prebuilt $hostDir))) {
        $dir = Get-ChildItem -Path $prebuilt -Directory | Select-Object -First 1
        if (-not $dir) { throw "no prebuilt toolchain directory under $prebuilt" }
        $hostDir = $dir.Name
    }
    $binDir = Join-Path $prebuilt "$hostDir\bin"
    if (-not (Test-Path (Join-Path $binDir "llvm-symbolizer.exe")) -or -not (Test-Path (Join-Path $binDir "clang.exe")) -or ((-not (Test-Path (Join-Path $binDir "lld.exe"))) -and (-not (Test-Path (Join-Path $binDir "ld.lld.exe"))))) {
        throw "llvm toolchain binaries not found under $prebuilt"
    }
    Add-Content -Path $gitHubPath -Value $binDir
    Write-Host "setup-ndk: installed to $dest"
    Write-Host "setup-ndk: llvm toolchain: $binDir"
} finally {
    Remove-Item -Recurse -Force $tmp -ErrorAction SilentlyContinue
}
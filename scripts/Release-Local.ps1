# Local build and GitHub release for WPods (ajjs1ajjs/wpods).
# Usage:
#   pwsh -NoProfile -File .\scripts\Release-Local.ps1
#   pwsh -NoProfile -File .\scripts\Release-Local.ps1 -Version 0.4.5
#   pwsh -NoProfile -File .\scripts\Release-Local.ps1 -Bump minor -Force
#   pwsh -NoProfile -File .\scripts\Release-Local.ps1 -SeedNativeFrom 'C:\Program Files\WPods' -RebuildHelper -SkipPublish
param(
    [ValidateSet('patch', 'minor', 'major')][string]$Bump = 'patch',
    [ValidatePattern('^(\d+\.\d+\.\d+)?$')][string]$Version = '',
    [string]$SeedNativeFrom = '',
    [string]$Notes = '',
    [string]$NotesFile = '',
    [switch]$RebuildHelper,
    [switch]$SkipLint,
    [switch]$SkipPublish,
    [switch]$Force
)

$ErrorActionPreference = 'Stop'
$RepoRoot = Split-Path -Parent $PSScriptRoot
Set-Location $RepoRoot
$RepoSlug = 'ajjs1ajjs/wpods'

function Fail([string]$Message) {
    Write-Host "::error::$Message"
    exit 1
}

function Invoke-Native([scriptblock]$Block) {
    $prev = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        & $Block | Out-Host
        return [int]$LASTEXITCODE
    } finally {
        $ErrorActionPreference = $prev
    }
}

foreach ($tool in @('git', 'gh', 'dotnet', 'node', 'npm')) {
    if (-not (Get-Command $tool -ErrorAction SilentlyContinue)) {
        Fail "$tool not found in PATH"
    }
}
if ((Invoke-Native { gh auth status 2>&1 | Out-Null }) -ne 0) { Fail 'gh not authenticated (run gh auth login)' }

if (-not $SkipPublish) {
    if (git status --porcelain) { Fail 'working tree is dirty - commit or stash first' }
    if ((git branch --show-current) -ne 'main') { Fail 'release must run from main' }
    if ((Invoke-Native { git fetch origin main }) -ne 0) { Fail 'git fetch origin failed' }
    $div = (git rev-list --left-right --count origin/main...HEAD).Trim() -split '\s+'
    if ($div.Count -ne 2 -or $div[0] -ne '0' -or $div[1] -ne '0') {
        Fail 'main must match origin/main before release'
    }
}

$buildPs1 = Join-Path $RepoRoot 'build.ps1'
$buildText = [IO.File]::ReadAllText($buildPs1)
if ($buildText -notmatch "(?m)^\`$Version = '(\d+\.\d+\.\d+)'") {
    Fail 'Could not parse $Version from build.ps1'
}
$currentVer = $Matches[1]

if ($Version) {
    $next = $Version
} else {
    $v = [version]$currentVer
    $next = switch ($Bump) {
        'major' { "$($v.Major + 1).0.0" }
        'minor' { "$($v.Major).$($v.Minor + 1).0" }
        default { "$($v.Major).$($v.Minor).$($v.Build + 1)" }
    }
}
$tag = "v$next"
if (-not $SkipPublish -and [version]$next -le [version]$currentVer) {
    Fail "Version $next must be newer than $currentVer"
}
if ($NotesFile -and -not (Test-Path -LiteralPath $NotesFile -PathType Leaf)) {
    Fail "NotesFile not found: $NotesFile"
}

if (-not $SkipPublish) {
    $prev = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        git rev-parse -q --verify "refs/tags/$tag" 2>&1 | Out-Null
        $localTagExists = ($LASTEXITCODE -eq 0)
        $remoteTagOut = git ls-remote --tags origin "refs/tags/$tag"
        if ($LASTEXITCODE -ne 0) { Fail "git ls-remote failed ($LASTEXITCODE)" }
    } finally {
        $ErrorActionPreference = $prev
    }
    if ($localTagExists) { Fail "Local tag $tag already exists" }
    if ($remoteTagOut) { Fail "Remote tag $tag already exists on origin" }
}

if (-not $SkipPublish -and -not $Force) {
    $ans = Read-Host "Build and publish $RepoSlug $tag? [y/N]"
    if ($ans -notin @('y', 'Y', 'yes', 'YES')) { exit 0 }
}

$nativeBin = Join-Path $RepoRoot '.build\native\bin'
$modelDir = Join-Path $nativeBin 'models'
$requiredNative = @(
    'avcodec-61.dll',
    'avutil-59.dll',
    'swresample-5.dll',
    'rnnoise.dll',
    'wpods_native.dll',
    'deepfilter.dll',
    'DeepFilterNet3_onnx.tar.gz',
    'webrtc_apm.dll',
    'onnxruntime.dll',
    'models\dpdfnet2_48khz_hr.onnx',
    'models\dpdfnet8_48khz_hr.onnx',
    'models\fastenhancer48k_t.onnx',
    'models\fastenhancer48k_b.onnx',
    'models\fastenhancer48k_s.onnx',
    'models\fastenhancer48k_m.onnx',
    'models\fastenhancer48k_l.onnx',
    'models\gtcrn_simple.onnx',
    'models\fevd_gtcrn_spec.onnx',
    'models\nsnet2_48k.onnx'
)

if ($SeedNativeFrom) {
    if (-not (Test-Path $SeedNativeFrom)) { Fail "SeedNativeFrom path not found: $SeedNativeFrom" }
    New-Item -ItemType Directory -Force $nativeBin, $modelDir | Out-Null
    foreach ($rel in $requiredNative) {
        $dst = Join-Path $nativeBin $rel
        if (-not (Test-Path $dst)) {
            $srcFile = Join-Path $SeedNativeFrom $rel
            if (Test-Path $srcFile) {
                Copy-Item $srcFile $dst
            }
        }
    }
    $fetchModelsPath = Join-Path $RepoRoot 'native\fetch-models.ps1'
    $fetchModelsText = [IO.File]::ReadAllText($fetchModelsPath)
    $modelMatches = [regex]::Matches($fetchModelsText, "'([^']+\.onnx)'\s*=\s*[^,]+,\s*'([0-9A-Fa-f]{64})'")
    foreach ($m in $modelMatches) {
        $modelName = $m.Groups[1].Value
        $expectedHash = $m.Groups[2].Value.ToUpperInvariant()
        $modelFile = Join-Path $modelDir $modelName
        if (Test-Path $modelFile) {
            $actualHash = (Get-FileHash $modelFile -Algorithm SHA256).Hash.ToUpperInvariant()
            if ($actualHash -ne $expectedHash) {
                Fail "SHA-256 mismatch for seeded model $modelName`: got $actualHash, expected $expectedHash"
            }
        }
    }
}

$pwshCmd = Get-Command pwsh -ErrorAction SilentlyContinue
$shellExe = if ($pwshCmd) { $pwshCmd.Source } else { (Get-Process -Id $PID).Path }

if ($RebuildHelper) {
    $helperScript = Join-Path $RepoRoot 'native\build-helper.ps1'
    $prevPref = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        & $shellExe -NoProfile -File $helperScript
        $helperExit = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $prevPref
    }
    if ($helperExit -ne 0) { Fail "build-helper.ps1 failed ($helperExit)" }
}

if (-not $SkipLint) {
    $uiDir = Join-Path $RepoRoot 'ui'
    Push-Location $uiDir
    try {
        $installed = Get-Item (Join-Path $uiDir 'node_modules\.package-lock.json') -ErrorAction Ignore
        if (-not $installed -or (Get-Item (Join-Path $uiDir 'package-lock.json')).LastWriteTimeUtc -gt $installed.LastWriteTimeUtc) {
            if ((Invoke-Native { npm ci }) -ne 0) { Fail 'npm ci failed' }
        }
        if ((Invoke-Native { npm run lint }) -ne 0) { Fail 'UI lint (npm run lint) failed' }
    } finally {
        Pop-Location
    }
}

$hasAllNative = $true
foreach ($rel in $requiredNative) {
    if (-not (Test-Path (Join-Path $nativeBin $rel))) {
        $hasAllNative = $false
        break
    }
}

$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
$versionModified = $false
$setup = Join-Path $RepoRoot 'dist\WPods-Setup.exe'
$sumsPath = Join-Path $RepoRoot 'dist\SHA256SUMS.txt'

try {
    if (-not $SkipPublish -and $next -ne $currentVer) {
        $updated = $buildText -replace "(?m)^(\`$Version = ')\d+\.\d+\.\d+(')", "`${1}$next`$2"
        [IO.File]::WriteAllText($buildPs1, $updated, $utf8NoBom)
        $versionModified = $true
    }

    $prevPref = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        if ($hasAllNative) {
            & $shellExe -NoProfile -File $buildPs1 -SkipNative
        } else {
            & $shellExe -NoProfile -File $buildPs1
        }
        $buildExit = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $prevPref
    }
    if ($buildExit -ne 0) { throw "build.ps1 failed ($buildExit)" }

    if (-not (Test-Path $setup)) { throw "Missing $setup" }
    $hash = (Get-FileHash $setup -Algorithm SHA256).Hash.ToLowerInvariant()
    [IO.File]::WriteAllText($sumsPath, "$hash  WPods-Setup.exe`n", $utf8NoBom)
    Write-Host "SHA256: $hash  WPods-Setup.exe"
} catch {
    if ($versionModified) {
        [IO.File]::WriteAllText($buildPs1, $buildText, $utf8NoBom)
    }
    Fail $_.Exception.Message
}

if ($SkipPublish) {
    Write-Host "SkipPublish set; local artifact ready at $setup"
    exit 0
}

if ($versionModified) {
    if ((Invoke-Native { git add build.ps1 }) -ne 0) { Fail 'git add build.ps1 failed' }
    if ((Invoke-Native { git commit -m "chore: bump version to $next" }) -ne 0) { Fail 'git commit failed' }
}

if ((Invoke-Native { git tag -a $tag -m "WPods $tag (local build)" }) -ne 0) { Fail "git tag $tag failed" }
if ((Invoke-Native { git push --atomic origin main "refs/tags/$tag" }) -ne 0) { Fail 'git push failed' }

if ($NotesFile) {
    if (-not (Test-Path $NotesFile)) { Fail "NotesFile not found: $NotesFile" }
    $releaseNotes = [IO.File]::ReadAllText($NotesFile)
} elseif ($Notes) {
    $releaseNotes = $Notes
} else {
    $releaseNotes = @"
Local build of WPods $tag (fork of FPNDev/wpods).

Synced with upstream ``FPNDev/wpods``, configured for fork updates (``ajjs1ajjs/wpods``), and verified locally.
Unsigned local build (``SHA256SUMS.txt`` included).
"@
}

if ((Invoke-Native { gh release create $tag $setup $sumsPath -R $RepoSlug --title $tag --notes $releaseNotes }) -ne 0) {
    Fail "gh release create $tag failed"
}
Write-Host "Published $RepoSlug $tag"

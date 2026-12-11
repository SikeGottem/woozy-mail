<#
.SYNOPSIS
    Builds, tests, verifies, and packages Woozy Mail for Windows 10/11 locally (no GitHub Actions required).

.DESCRIPTION
    One-command local Windows build pipeline:
      1. Verifies Swift 6.2+, MSVC/Windows SDK, and (unless -SkipElectron) Node.js 20+/npm.
      2. Builds CWinSecurity, CSQLite, WoozyGeometry, all 11 Swift backend libraries, WoozyMailBridge.exe, and WoozyMailCheck.exe.
      3. Unless -SkipTests, runs all 12 Swift backend test targets and executes WoozyMailCheck.exe.
      4. Bundles WoozyMailBridge.exe and required Swift runtime DLLs (including _FoundationICU.dll) into windows\resources\bin\.
      5. Unless -SkipElectron, builds and tests the Electron + React desktop app (npm ci, typecheck, test, build).
      6. Unless -SkipElectron or -SkipPackage, validates windows\resources\icon.* and creates the Windows installer via electron-builder (--win --publish never).

.PARAMETER Configuration
    Swift build configuration: "Release" (default) or "Debug".

.PARAMETER TestConfiguration
    Swift configuration used for `swift test`: "Debug" (default, required for @testable imports) or "Release".

.PARAMETER SkipTests
    Skip running `swift test`, `WoozyMailCheck.exe`, and `npm run test`.

.PARAMETER SkipElectron
    Build and verify only the Swift backend (skip Node.js / Electron / installer packaging).

.PARAMETER SkipPackage
    Build and test Electron + React, but skip running `electron-builder` installer packaging.

.PARAMETER Clean
    Remove Swift `.build` and `windows\resources\bin` before building.

.EXAMPLE
    .\Scripts\build-windows.ps1
    Full Release build, test, verification, Electron build, and Windows installer packaging.

.EXAMPLE
    .\Scripts\build-windows.ps1 -Configuration Debug -SkipPackage
    Fast Debug iteration with tests and Electron build, skipping installer creation.

.EXAMPLE
    .\Scripts\build-windows.ps1 -SkipElectron
    Build and verify the Swift backend and WoozyMailBridge.exe only.
#>
[CmdletBinding()]
param(
    [ValidateSet("Release", "Debug")]
    [string]$Configuration = "Release",
    [ValidateSet("Debug", "Release")]
    [string]$TestConfiguration = "Debug",
    [switch]$SkipTests,
    [switch]$SkipElectron,
    [switch]$SkipPackage,
    [switch]$Clean
)

$ErrorActionPreference = "Stop"
Set-StrictMode -Version Latest

function Write-Step {
    param([string]$Message)
    Write-Host ""
    Write-Host "==> $Message" -ForegroundColor Cyan
}

function Invoke-Checked {
    param(
        [string]$Executable,
        [string[]]$Arguments,
        [string]$WorkingDirectory = $PWD.Path
    )
    Push-Location $WorkingDirectory
    try {
        Write-Host "  $Executable $($Arguments -join ' ')" -ForegroundColor DarkGray
        $global:LASTEXITCODE = 0
        & $Executable @Arguments
        if ($LASTEXITCODE -ne 0) {
            throw "Command failed with exit code ${LASTEXITCODE}: $Executable $($Arguments -join ' ')"
        }
    } finally {
        Pop-Location
    }
}

function Get-SafeParentPath {
    param(
        [string]$Path,
        [int]$Levels = 1
    )
    $current = $Path
    for ($i = 0; $i -lt $Levels; $i++) {
        if ([string]::IsNullOrWhiteSpace($current)) { return $null }
        $current = Split-Path -Parent $current
    }
    if ([string]::IsNullOrWhiteSpace($current)) { return $null }
    return $current
}

function Get-SwiftBinPath {
    param(
        [string]$Config,
        [string]$RepoRoot
    )
    Push-Location $RepoRoot
    try {
        $global:LASTEXITCODE = 0
        $lines = @(& swift build -c $Config --show-bin-path)
        if ($LASTEXITCODE -ne 0) {
            throw "swift build -c $Config --show-bin-path failed with exit code $LASTEXITCODE"
        }
        $nonEmpty = @($lines | Where-Object { $_ -and $_.Trim() -ne "" })
        if ($nonEmpty.Count -eq 0) {
            throw "swift build -c $Config --show-bin-path returned empty output"
        }
        return $nonEmpty[$nonEmpty.Count - 1].Trim()
    } finally {
        Pop-Location
    }
}

function Require-Command {
    param([string]$Name, [string]$InstallHint)
    $cmd = Get-Command $Name -ErrorAction SilentlyContinue
    if (-not $cmd) {
        throw "Required tool '$Name' was not found on PATH. $InstallHint"
    }
    return $cmd.Source
}

function Copy-SwiftRuntimeDLLs {
    param(
        [string]$SwiftBinDir,
        [string]$TargetDir
    )
    # Detect active Swift version (e.g. 6.2.1) so matching Runtimes\<ver>\usr\bin is prioritized first.
    $swiftVersionTag = $null
    try {
        $global:LASTEXITCODE = 0
        $verText = (& swift --version) -join "`n"
        if ($verText -match 'Swift version (\d+\.\d+(?:\.\d+)?)') {
            $swiftVersionTag = $Matches[1]
        }
    } catch {
        $swiftVersionTag = $null
    }

    $runtimeDirs = New-Object System.Collections.Generic.List[string]
    $toolchainDirs = New-Object System.Collections.Generic.List[string]

    if ($env:SWIFT_RUNTIME_DIR -and (Test-Path $env:SWIFT_RUNTIME_DIR)) {
        $runtimeDirs.Add($env:SWIFT_RUNTIME_DIR)
    }

    $swiftc = Get-Command swiftc -ErrorAction SilentlyContinue
    if ($swiftc -and $swiftc.Source) {
        $toolchainBin = Get-SafeParentPath $swiftc.Source 1
        if ($toolchainBin) {
            $toolchainDirs.Add($toolchainBin)
            # Official Swift Windows installer layout: ...\Toolchains\<ver>\usr\bin -> ...\Runtimes\<ver>\usr\bin
            $swiftRoot = Get-SafeParentPath $toolchainBin 4
            if ($swiftRoot -and (Test-Path (Join-Path $swiftRoot "Runtimes"))) {
                Get-ChildItem -Path (Join-Path $swiftRoot "Runtimes") -Recurse -Directory -Filter "bin" -ErrorAction SilentlyContinue |
                    ForEach-Object { $runtimeDirs.Add($_.FullName) }
            }
        }
    }

    if ($env:SDKROOT) {
        $sdkParent = Get-SafeParentPath $env:SDKROOT 2
        if ($sdkParent -and (Test-Path (Join-Path $sdkParent "Runtimes"))) {
            Get-ChildItem -Path (Join-Path $sdkParent "Runtimes") -Recurse -Directory -Filter "bin" -ErrorAction SilentlyContinue |
                ForEach-Object { $runtimeDirs.Add($_.FullName) }
        }
    }

    # Standard system Swift runtime install locations as fallback
    foreach ($root in @("C:\Program Files\Swift\Runtimes", "$env:LOCALAPPDATA\Programs\Swift\Runtimes")) {
        if ($root -and (Test-Path $root)) {
            Get-ChildItem -Path $root -Recurse -Directory -Filter "bin" -ErrorAction SilentlyContinue |
                ForEach-Object { $runtimeDirs.Add($_.FullName) }
        }
    }

    $uniqueRuntimeDirs = @($runtimeDirs | Select-Object -Unique)
    if ($swiftVersionTag -and $uniqueRuntimeDirs.Count -gt 1) {
        $matching = @($uniqueRuntimeDirs | Where-Object { $_ -like "*$swiftVersionTag*" })
        $other = @($uniqueRuntimeDirs | Where-Object { $_ -notlike "*$swiftVersionTag*" })
        $uniqueRuntimeDirs = @($matching + $other)
    }

    $copied = 0
    $seen = New-Object System.Collections.Generic.HashSet[string]([System.StringComparer]::OrdinalIgnoreCase)
    $excludeTestDlls = '^(Testing|XCTest|swift-testing)'
    $toolchainRuntimeRegex = '^(swift|Foundation|_FoundationICU|dispatch|BlocksRuntime|icu|zlib|libxml2|libcurl|Synchronization)'

    # 1. Redistributable Runtimes\...\usr\bin FIRST (copies all runtime DLLs including _FoundationICU.dll, excluding test-only DLLs)
    foreach ($dir in $uniqueRuntimeDirs) {
        if (-not (Test-Path $dir)) { continue }
        Get-ChildItem -Path $dir -Filter "*.dll" -File -ErrorAction SilentlyContinue | ForEach-Object {
            $name = $_.Name
            if ($name -notmatch $excludeTestDlls) {
                if ($seen.Add($name)) {
                    Copy-Item -Force $_.FullName (Join-Path $TargetDir $name)
                    $copied++
                }
            }
        }
    }

    # 2. Fallback to toolchain bin ONLY for runtime DLLs not already found in Runtimes
    foreach ($dir in ($toolchainDirs | Select-Object -Unique)) {
        if (-not (Test-Path $dir)) { continue }
        Get-ChildItem -Path $dir -Filter "*.dll" -File -ErrorAction SilentlyContinue | ForEach-Object {
            $name = $_.Name
            if (($name -match $toolchainRuntimeRegex) -and ($name -notmatch $excludeTestDlls)) {
                if ($seen.Add($name)) {
                    Copy-Item -Force $_.FullName (Join-Path $TargetDir $name)
                    $copied++
                }
            }
        }
    }

    # 3. Include any DLLs emitted alongside WoozyMailBridge.exe in the SwiftPM build directory.
    if (Test-Path $SwiftBinDir) {
        Get-ChildItem -Path $SwiftBinDir -Filter "*.dll" -File -ErrorAction SilentlyContinue | ForEach-Object {
            if ($_.Name -notmatch $excludeTestDlls -and $seen.Add($_.Name)) {
                Copy-Item -Force $_.FullName (Join-Path $TargetDir $_.Name)
                $copied++
            }
        }
    }

    if ($copied -le 0) {
        throw "No Swift runtime DLLs were copied into $TargetDir. Set SWIFT_RUNTIME_DIR or verify Swift for Windows runtime installation."
    }

    $mandatoryDlls = @(
        "swiftCore.dll",
        "FoundationEssentials.dll",
        "FoundationInternationalization.dll",
        "_FoundationICU.dll",
        "dispatch.dll",
        "BlocksRuntime.dll"
    )
    $missingMandatory = @($mandatoryDlls | Where-Object { -not (Test-Path (Join-Path $TargetDir $_)) })
    if ($missingMandatory.Count -gt 0) {
        throw "Missing mandatory Swift runtime DLL(s) in ${TargetDir}: $($missingMandatory -join ', '). Clean Windows PCs will fail with 0xC0000135."
    }

    Write-Host "  Bundled $copied Swift runtime DLL(s) into $TargetDir" -ForegroundColor Green

    # 4. Optional dumpbin /dependents verification when running under MSVC Developer PowerShell
    $dumpbin = Get-Command dumpbin -ErrorAction SilentlyContinue
    $bundledExe = Join-Path $TargetDir "WoozyMailBridge.exe"
    if ($dumpbin -and (Test-Path $bundledExe)) {
        $global:LASTEXITCODE = 0
        $depLines = @(& dumpbin /dependents $bundledExe)
        if ($LASTEXITCODE -eq 0) {
            $systemDllPattern = '^(KERNEL32|USER32|ADVAPI32|CRYPT32|WS2_32|BCRYPT|SHELL32|OLE32|OLEAUT32|NTDLL|SECUR32|SHLWAPI|IPHLPAPI|WINHTTP|RPCRT4|VERSION|GDI32|COMDLG32|COMCTL32|NETAPI32|USERENV|PSAPI|DBGHELP|UCRTBASE|API-MS-WIN-|EXT-MS-WIN-)'
            $msvcRedistPattern = '^(VCRUNTIME140|MSVCP140|CONCRT140)'
            $missingNonSystem = New-Object System.Collections.Generic.List[string]
            $msvcDeps = New-Object System.Collections.Generic.List[string]
            foreach ($line in $depLines) {
                if ($line -match '^\s+([A-Za-z0-9_.\-]+\.dll)\s*$') {
                    $dep = $Matches[1]
                    if ($dep -match $systemDllPattern) { continue }
                    if ($dep -match $msvcRedistPattern) {
                        if (-not (Test-Path (Join-Path $TargetDir $dep))) { $msvcDeps.Add($dep) }
                        continue
                    }
                    if (-not (Test-Path (Join-Path $TargetDir $dep))) {
                        $missingNonSystem.Add($dep)
                    }
                }
            }
            if ($msvcDeps.Count -gt 0) {
                Write-Host "  Note: Target Windows PCs require the Microsoft VC++ 2015-2022 Redistributable (x64) for: $($msvcDeps -join ', ')" -ForegroundColor Yellow
            }
            if ($missingNonSystem.Count -gt 0) {
                throw "dumpbin /dependents found unbundled non-system DLL(s) required by WoozyMailBridge.exe: $($missingNonSystem -join ', ')"
            }
            Write-Host "  Verified WoozyMailBridge.exe DLL imports via dumpbin /dependents" -ForegroundColor Green
        }
    }
}

# 1. Resolve repository root & verify prerequisites
$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
$SwiftConfig = $Configuration.ToLowerInvariant()
$WindowsAppDir = Join-Path $RepoRoot "windows"
$BundleDir = Join-Path $WindowsAppDir "resources\bin"

Write-Step "Checking Windows build prerequisites"
$swiftPath = Require-Command "swift" "Install Swift 6.2+ for Windows from https://www.swift.org/install/windows/ (winget install --id Swift.Toolchain -e)."
Write-Host "  Swift: $swiftPath"
Invoke-Checked "swift" @("--version") $RepoRoot

if (-not $SkipElectron) {
    $nodePath = Require-Command "node" "Install Node.js 22 LTS from https://nodejs.org/ (winget install OpenJS.NodeJS.LTS)."
    $npmPath = Require-Command "npm" "Install Node.js 22 LTS (includes npm)."
    Write-Host "  Node:  $nodePath"
    Write-Host "  npm:   $npmPath"
    Invoke-Checked "node" @("--version") $RepoRoot
    Invoke-Checked "npm" @("--version") $RepoRoot
}

if ($Clean) {
    Write-Step "Cleaning previous build artifacts"
    $buildPath = Join-Path $RepoRoot ".build"
    if (Test-Path $buildPath) { Remove-Item -Recurse -Force $buildPath }
    if (Test-Path $BundleDir) { Remove-Item -Recurse -Force $BundleDir }
}

# 2. Build C shims, WoozyGeometry, all 11 Swift backend libraries, WoozyMailBridge, and WoozyMailCheck
Write-Step "Building Swift backend ($Configuration)"
$libraryTargets = @(
    "CWinSecurity",
    "CSQLite",
    "WoozyGeometry",
    "WoozyMailCore",
    "WoozyMailGmail",
    "WoozyMailOutlook",
    "WoozyMailIMAP",
    "WoozyMailClaude",
    "WoozyMailLocal",
    "WoozyMailCalendar",
    "WoozyMailEvents",
    "WoozyMailTodo",
    "WoozyMailService",
    "WoozyTodoCore"
)
foreach ($target in $libraryTargets) {
    Invoke-Checked "swift" @("build", "-c", $SwiftConfig, "--target", $target) $RepoRoot
}
Invoke-Checked "swift" @("build", "-c", $SwiftConfig, "--product", "WoozyMailBridge") $RepoRoot
Invoke-Checked "swift" @("build", "-c", $SwiftConfig, "--product", "WoozyMailCheck") $RepoRoot

$SwiftBinDir = Get-SwiftBinPath -Config $SwiftConfig -RepoRoot $RepoRoot
$BridgeExe = Join-Path $SwiftBinDir "WoozyMailBridge.exe"
$CheckExe = Join-Path $SwiftBinDir "WoozyMailCheck.exe"

if (-not (Test-Path $BridgeExe)) { throw "Expected WoozyMailBridge.exe at $BridgeExe" }
if (-not (Test-Path $CheckExe)) { throw "Expected WoozyMailCheck.exe at $CheckExe" }

# 3. Run all 12 Swift backend test targets & WoozyMailCheck.exe
if (-not $SkipTests) {
    $SwiftTestConfig = $TestConfiguration.ToLowerInvariant()
    Write-Step "Running all 12 Swift backend test targets ($TestConfiguration)"
    if ($SwiftTestConfig -ne $SwiftConfig) {
        Write-Host "  Note: swift test uses -c $SwiftTestConfig (for @testable imports) while packaged binaries use -c $SwiftConfig." -ForegroundColor DarkGray
    }
    $prevBridgePath = $env:WOOZY_MAIL_BRIDGE_PATH
    try {
        $env:WOOZY_MAIL_BRIDGE_PATH = $BridgeExe
        Invoke-Checked "swift" @("test", "-c", $SwiftTestConfig) $RepoRoot

        Write-Step "Running WoozyMailCheck.exe end-to-end verification"
        Invoke-Checked $CheckExe @() $RepoRoot
    } finally {
        $env:WOOZY_MAIL_BRIDGE_PATH = $prevBridgePath
    }
}

# 4. Bundle WoozyMailBridge.exe + Swift runtime DLLs into windows\resources\bin\
Write-Step "Bundling WoozyMailBridge.exe and Swift runtime DLLs"
New-Item -ItemType Directory -Force -Path $BundleDir | Out-Null
Copy-Item -Force $BridgeExe (Join-Path $BundleDir "WoozyMailBridge.exe")
Copy-SwiftRuntimeDLLs -SwiftBinDir $SwiftBinDir -TargetDir $BundleDir

# 4b. Stage bundled Google Desktop OAuth config (when available, never tracked in git)
$StagedOAuthPath = Join-Path $BundleDir "google-oauth.json"
if (Test-Path $StagedOAuthPath) { Remove-Item -Force $StagedOAuthPath }
if ($env:WOOZY_SKIP_GOOGLE_OAUTH -ne "1") {
    $oauthClientId = $null
    $oauthClientSecret = $null
    if (-not [string]::IsNullOrWhiteSpace($env:WOOZY_GOOGLE_CLIENT_ID) -or -not [string]::IsNullOrWhiteSpace($env:WOOZY_GOOGLE_CLIENT_SECRET)) {
        $oauthClientId = "$($env:WOOZY_GOOGLE_CLIENT_ID)".Trim()
        $oauthClientSecret = "$($env:WOOZY_GOOGLE_CLIENT_SECRET)".Trim()
    } else {
        $oauthCandidates = @()
        if (-not [string]::IsNullOrWhiteSpace($env:WOOZY_GOOGLE_OAUTH_FILE)) {
            if (-not (Test-Path $env:WOOZY_GOOGLE_OAUTH_FILE)) {
                throw "WOOZY_GOOGLE_OAUTH_FILE does not exist: $($env:WOOZY_GOOGLE_OAUTH_FILE)"
            }
            $oauthCandidates += $env:WOOZY_GOOGLE_OAUTH_FILE
        } else {
            $localOAuth = Join-Path $RepoRoot "Scripts\google-oauth.local.json"
            if (Test-Path $localOAuth) { $oauthCandidates += $localOAuth }
        }
        foreach ($cand in $oauthCandidates) {
            $rawJson = [System.IO.File]::ReadAllText($cand, [System.Text.Encoding]::UTF8).TrimStart([char]0xFEFF)
            $parsed = $rawJson | ConvertFrom-Json
            if ($null -ne $parsed.PSObject.Properties["installed"]) {
                $body = $parsed.installed
            } elseif ($null -ne $parsed.PSObject.Properties["web"]) {
                throw "Google OAuth JSON at $cand is a Web application client; use a Desktop app ('installed') OAuth client JSON instead."
            } else {
                $body = $parsed
            }
            $oauthClientId = "$($body.client_id)".Trim()
            $oauthClientSecret = "$($body.client_secret)".Trim()
            break
        }
    }
    if (-not [string]::IsNullOrWhiteSpace($oauthClientId) -or -not [string]::IsNullOrWhiteSpace($oauthClientSecret)) {
        if (-not $oauthClientId.EndsWith(".apps.googleusercontent.com") -or $oauthClientId.Length -le ".apps.googleusercontent.com".Length -or ($oauthClientId -match '\s')) {
            throw "Invalid Google Desktop OAuth client_id: must be a non-empty *.apps.googleusercontent.com identifier."
        }
        if ([string]::IsNullOrWhiteSpace($oauthClientSecret) -or ($oauthClientSecret -match '\s')) {
            throw "Missing or invalid Google Desktop OAuth client_secret (required by Google even with PKCE)."
        }
        $payload = @{ client_id = $oauthClientId; client_secret = $oauthClientSecret } | ConvertTo-Json -Compress
        $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
        [System.IO.File]::WriteAllText($StagedOAuthPath, $payload, $utf8NoBom)
        Write-Host "  Staged bundled Google Desktop OAuth config at $StagedOAuthPath" -ForegroundColor DarkGray
    }
}

# 5. Build, test, and package the Windows Electron + React desktop app
if (-not $SkipElectron) {
    $packageJson = Join-Path $WindowsAppDir "package.json"
    if (-not (Test-Path $packageJson)) {
        throw "Electron app not found at $packageJson. Pass -SkipElectron to build only the Swift backend."
    }

    Write-Step "Installing Windows Electron + React dependencies"
    if (Test-Path (Join-Path $WindowsAppDir "package-lock.json")) {
        Invoke-Checked "npm" @("ci") $WindowsAppDir
    } else {
        Invoke-Checked "npm" @("install") $WindowsAppDir
    }

    Write-Step "Typechecking Windows Electron + React app"
    Invoke-Checked "npm" @("run", "typecheck") $WindowsAppDir

    if (-not $SkipTests) {
        Write-Step "Running Windows Electron + React unit tests"
        Invoke-Checked "npm" @("run", "test") $WindowsAppDir
    }

    Write-Step "Building Windows Electron + React app"
    Invoke-Checked "npm" @("run", "build") $WindowsAppDir

    if (-not $SkipPackage) {
        Write-Step "Verifying native Windows packaging inputs"
        $requiredResources = @(
            (Join-Path $WindowsAppDir "resources\icon.ico"),
            (Join-Path $WindowsAppDir "resources\icon.png"),
            (Join-Path $WindowsAppDir "resources\tray-icon.png"),
            (Join-Path $BundleDir "WoozyMailBridge.exe")
        )
        $missingResources = @($requiredResources | Where-Object { -not (Test-Path $_) })
        if ($missingResources.Count -gt 0) {
            throw "Missing required Windows packaging input(s): $($missingResources -join ', ')"
        }

        Write-Step "Packaging Windows installer (electron-builder)"
        Invoke-Checked "npx" @("electron-builder", "--win", "--publish", "never") $WindowsAppDir
    }
}

# 6. Summary
Write-Step "Build complete!"
Write-Host "  Configuration : $Configuration" -ForegroundColor Green
Write-Host "  Bridge binary : $BridgeExe" -ForegroundColor Green
Write-Host "  Check binary  : $CheckExe" -ForegroundColor Green
Write-Host "  Bundled dir   : $BundleDir" -ForegroundColor Green
if (-not $SkipElectron -and -not $SkipPackage) {
    $releaseDir = Join-Path $WindowsAppDir "release"
    if (Test-Path $releaseDir) {
        Get-ChildItem -Path $releaseDir -File -ErrorAction SilentlyContinue |
            Where-Object { $_.Extension -in @(".exe", ".msi", ".zip") } |
            ForEach-Object {
                Write-Host "  Installer     : $($_.FullName)" -ForegroundColor Green
            }
    }
}

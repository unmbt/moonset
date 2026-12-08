param (
    [switch]$Uninstall,
    [string]$Version = $env:MOONSET_VERSION
)

$ErrorActionPreference = "Stop"

# Ensure TLS 1.2 is enabled on Windows PowerShell 5.1
try {
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
} catch {
}

$Repo = "unmbt/moonset"
$InstallDir = "$env:USERPROFILE\.unmbt"
$BinName = "moonset.exe"
$BinPath = Join-Path $InstallDir $BinName
$Headers = @{ "User-Agent" = "moonset-installer" }

if ($Uninstall) {
    Write-Host "Uninstalling $BinName..." -ForegroundColor Cyan
    $Removed = $false
    if (Test-Path $BinPath) {
        Remove-Item -Path $BinPath -Force
        $Removed = $true
    }
    $LicenseDir = Join-Path $InstallDir "licenses\moonset"
    if (Test-Path $LicenseDir) {
        Remove-Item -Path $LicenseDir -Recurse -Force
        $Removed = $true
    }
    if ($Removed) {
        Write-Host "Uninstalled successfully." -ForegroundColor Green
    } else {
        Write-Host "Not installed." -ForegroundColor Yellow
    }
    return
}

$Arch = if ($env:PROCESSOR_ARCHITECTURE) { $env:PROCESSOR_ARCHITECTURE.ToLowerInvariant() } else { "" }
if ($Arch -eq "amd64") {
    $AssetName = "moonset-win32-x64.exe"
    $LicensesAsset = "licenses-win32-x64.tar.gz"
} else {
    Write-Host "Unsupported architecture: $Arch (only amd64/x64 is currently prebuilt)" -ForegroundColor Red
    exit 1
}

if ($Version) {
    $TargetTag = if ($Version.StartsWith("v")) { $Version } else { "v$Version" }
    $ReleaseUri = "https://api.github.com/repos/$Repo/releases/tags/$TargetTag"
} else {
    $ReleaseUri = "https://api.github.com/repos/$Repo/releases/latest"
}

Write-Host "Fetching release info from GitHub..." -ForegroundColor Cyan
try {
    $Release = Invoke-RestMethod -Uri $ReleaseUri -Headers $Headers
    $TargetVersion = $Release.tag_name.TrimStart('v')
    $DownloadUrl = ($Release.assets | Where-Object { $_.name -eq $AssetName } | Select-Object -First 1).browser_download_url
    $LicensesUrl = ($Release.assets | Where-Object { $_.name -eq $LicensesAsset } | Select-Object -First 1).browser_download_url
    $ChecksumUrl = ($Release.assets | Where-Object { $_.name -eq "SHA256SUMS" } | Select-Object -First 1).browser_download_url
} catch {
    Write-Host "Failed to fetch release info. Please check your network or verify a Release exists." -ForegroundColor Red
    exit 1
}

if (-not $TargetVersion -or -not $DownloadUrl -or -not $ChecksumUrl) {
    Write-Host "Failed to locate $AssetName or SHA256SUMS in the release." -ForegroundColor Red
    exit 1
}

if (Test-Path $BinPath) {
    $CurrentRaw = (& $BinPath -V 2>$null)
    if (-not $CurrentRaw) {
        $CurrentRaw = (& $BinPath --version 2>$null)
    }
    $CurrentVersion = if ($CurrentRaw) { "$CurrentRaw".Trim() -replace '^moonset\s+', '' } else { "unknown" }
    $InstalledLicenseDir = Join-Path $InstallDir "licenses\moonset"
    if ($CurrentVersion -eq $TargetVersion -and (-not $LicensesUrl -or (Test-Path $InstalledLicenseDir))) {
        Write-Host "✨ You already have moonset v$TargetVersion installed at $BinPath." -ForegroundColor Green
        return
    } else {
        Write-Host "🚀 Updating moonset from $CurrentVersion to $TargetVersion..." -ForegroundColor Cyan
    }
} else {
    Write-Host "🚀 Installing moonset v$TargetVersion..." -ForegroundColor Cyan
}

if (-not (Test-Path $InstallDir)) {
    New-Item -ItemType Directory -Force -Path $InstallDir | Out-Null
}

Write-Host "Downloading $AssetName and SHA256SUMS..." -ForegroundColor Cyan
$TempDir = Join-Path ([System.IO.Path]::GetTempPath()) ("moonset-install-" + [Guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Force -Path $TempDir | Out-Null
$TempBin = Join-Path $TempDir $AssetName
$TempLicenses = Join-Path $TempDir $LicensesAsset
$TempSum = Join-Path $TempDir "SHA256SUMS"

try {
    Invoke-WebRequest -Uri $DownloadUrl -Headers $Headers -OutFile $TempBin -ErrorAction Stop
    Invoke-WebRequest -Uri $ChecksumUrl -Headers $Headers -OutFile $TempSum -ErrorAction Stop
    if ($LicensesUrl) {
        Invoke-WebRequest -Uri $LicensesUrl -Headers $Headers -OutFile $TempLicenses -ErrorAction Stop
    }

    if (-not (Test-Path $TempBin) -or (Get-Item $TempBin).Length -eq 0) {
        throw "The downloaded file is empty."
    }

    $SumLines = Get-Content -Path $TempSum
    $Pattern = "^\s*([0-9a-fA-F]{64})\s+\*?" + [regex]::Escape($AssetName) + "\s*$"
    $ExpectedHash = $null
    foreach ($Line in $SumLines) {
        $Match = [regex]::Match($Line, $Pattern)
        if ($Match.Success) {
            $ExpectedHash = $Match.Groups[1].Value.ToLowerInvariant()
            break
        }
    }
    if (-not $ExpectedHash) {
        throw "Asset $AssetName not found in SHA256SUMS."
    }
    $ActualHash = (Get-FileHash -Path $TempBin -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($ActualHash -ne $ExpectedHash) {
        throw "SHA-256 checksum mismatch for ${AssetName}: expected $ExpectedHash, got $ActualHash"
    }

    if ($LicensesUrl) {
        $LicPattern = "^\s*([0-9a-fA-F]{64})\s+\*?" + [regex]::Escape($LicensesAsset) + "\s*$"
        $ExpectedLicHash = $null
        foreach ($Line in $SumLines) {
            $Match = [regex]::Match($Line, $LicPattern)
            if ($Match.Success) {
                $ExpectedLicHash = $Match.Groups[1].Value.ToLowerInvariant()
                break
            }
        }
        if (-not $ExpectedLicHash) {
            throw "Asset $LicensesAsset not found in SHA256SUMS."
        }
        $ActualLicHash = (Get-FileHash -Path $TempLicenses -Algorithm SHA256).Hash.ToLowerInvariant()
        if ($ActualLicHash -ne $ExpectedLicHash) {
            throw "SHA-256 checksum mismatch for ${LicensesAsset}: expected $ExpectedLicHash, got $ActualLicHash"
        }
    }

    Move-Item -Path $TempBin -Destination $BinPath -Force -ErrorAction Stop
    if ($LicensesUrl -and (Get-Command tar -ErrorAction SilentlyContinue)) {
        $TempLicensesExtract = Join-Path $TempDir "licenses-extract"
        New-Item -ItemType Directory -Force -Path $TempLicensesExtract | Out-Null
        & tar -xzf $TempLicenses -C $TempLicensesExtract
        if ($LASTEXITCODE -ne 0) {
            throw "Failed to extract $LicensesAsset."
        }
        $ExtractedLicenses = Join-Path $TempLicensesExtract "licenses"
        if (Test-Path $ExtractedLicenses) {
            $LicensesRoot = Join-Path $InstallDir "licenses"
            New-Item -ItemType Directory -Force -Path $LicensesRoot | Out-Null
            $TargetLicenses = Join-Path $LicensesRoot "moonset"
            if (Test-Path $TargetLicenses) {
                Remove-Item -Path $TargetLicenses -Recurse -Force
            }
            Move-Item -Path $ExtractedLicenses -Destination $TargetLicenses -Force -ErrorAction Stop
        }
    }
} catch {
    Write-Host "Failed to install ${AssetName}: $($_.Exception.Message)" -ForegroundColor Red
    throw
} finally {
    Remove-Item -Path $TempDir -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Host "`n✅ Installed moonset v$TargetVersion successfully to $BinPath" -ForegroundColor Green

$UserPath = [Environment]::GetEnvironmentVariable("PATH", "User")
$PathEntries = if ($UserPath) { $UserPath -split ";" | Where-Object { $_ } } else { @() }
if ($PathEntries -notcontains $InstallDir) {
    $NewPath = if ($UserPath -and -not $UserPath.EndsWith(";")) { "$UserPath;$InstallDir" } elseif ($UserPath) { "$UserPath$InstallDir" } else { $InstallDir }
    [Environment]::SetEnvironmentVariable("PATH", $NewPath, "User")
    Write-Host "✅ Automatically added $InstallDir to your User PATH!" -ForegroundColor Green
    Write-Host "💡 Note: You may need to restart your terminal for the changes to take effect." -ForegroundColor Yellow
} else {
    Write-Host "✅ $InstallDir is already in your PATH." -ForegroundColor Green
}

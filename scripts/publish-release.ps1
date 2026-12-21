# publish-release.ps1
# Builds the Windows (win-x64) and Linux (linux-x64) release from the same commit.
# Requires PowerShell 7 (pwsh): the Linux archive is written with System.Formats.Tar
# so the executable bit survives, which Compress-Archive / ZIP cannot do.
#Requires -Version 7.0
param(
    [Parameter(Mandatory=$true)]
    [string]$Version,
    [switch]$SkipTests,
    [Alias("CreateZip")]
    [switch]$CreateArchives
)

$ErrorActionPreference = "Stop"
$runtimes = @("win-x64", "linux-x64")
$publishRoot = "./publish"
$releasesDir = "./releases"
$testDir = "./publish-test"
$port = 15162
$projectFile = "WinWhisperServer.csproj"

# Files in the Linux build that must be executable (mode 755)
$linuxExecutables = @("WinWhisperServer")

function Stop-ServerProcess {
    param($Process)

    if ($Process -and -not $Process.HasExited) {
        Stop-Process -Id $Process.Id -Force -ErrorAction SilentlyContinue

        # Wait for process to fully exit (max 5 seconds)
        $waited = 0
        while (-not $Process.HasExited -and $waited -lt 50) {
            Start-Sleep -Milliseconds 100
            $waited++
        }

        if (-not $Process.HasExited) {
            Write-Host "  WARN: Process did not exit cleanly" -ForegroundColor Yellow
        }
    }
}

function Publish-Runtime {
    param(
        [string]$Runtime,
        [string]$OutputDir
    )

    dotnet publish $projectFile -c Release -r $Runtime --self-contained true -p:PublishSingleFile=true -o $OutputDir -v quiet

    if ($LASTEXITCODE -ne 0) {
        Write-Host "FAIL: Publish for $Runtime failed" -ForegroundColor Red
        exit 1
    }

    # Copy appsettings (not included in single-file)
    Copy-Item "appsettings.json" $OutputDir -Force

    # The Linux build of Faster Whisper XXL has no .exe extension
    if ($Runtime -like "linux-*") {
        $settingsPath = Join-Path $OutputDir "appsettings.json"
        $settings = Get-Content $settingsPath -Raw
        $patched = $settings -replace '("ExecutablePath"\s*:\s*"[^"]*?)\.exe"', '$1"'

        if ($patched -eq $settings) {
            Write-Host "  WARN: ExecutablePath in appsettings.json not adjusted for Linux (no .exe found)" -ForegroundColor Yellow
        }

        Set-Content $settingsPath $patched -NoNewline
    }
}

function Test-ServerStartup {
    param(
        [string]$Name,
        [string]$WorkingDirectory
    )

    $exePath = (Resolve-Path "$testDir/WinWhisperServer.exe").Path
    $process = Start-Process -FilePath $exePath -ArgumentList "--urls", "http://localhost:$port" -WorkingDirectory $WorkingDirectory -PassThru

    try {
        Start-Sleep -Seconds 3
        $null = Invoke-RestMethod "http://localhost:$port/api/settings" -TimeoutSec 5
        Write-Host "  PASS: $Name" -ForegroundColor Green
    } catch {
        Write-Host "  FAIL: $Name - $_" -ForegroundColor Red
        Stop-ServerProcess $process
        exit 1
    }

    Stop-ServerProcess $process
}

# Writes a .tar.gz with Unix permissions: directories and listed executables 755, everything else 644
function New-TarGzArchive {
    param(
        [string]$SourceDir,
        [string]$DestinationPath,
        [string[]]$ExecutableFiles
    )

    $root = (Resolve-Path $SourceDir).Path
    $dirMode = [System.IO.UnixFileMode]493   # 0755
    $fileMode = [System.IO.UnixFileMode]420  # 0644

    $fileStream = [System.IO.File]::Create((Join-Path (Get-Location) $DestinationPath))
    $gzip = [System.IO.Compression.GZipStream]::new($fileStream, [System.IO.Compression.CompressionLevel]::Optimal)
    $tar = [System.Formats.Tar.TarWriter]::new($gzip, [System.Formats.Tar.TarEntryFormat]::Pax, $false)

    try {
        foreach ($item in Get-ChildItem $root -Recurse -Force | Sort-Object FullName) {
            $relativePath = [System.IO.Path]::GetRelativePath($root, $item.FullName).Replace('\', '/')

            if ($item.PSIsContainer) {
                $entry = [System.Formats.Tar.PaxTarEntry]::new([System.Formats.Tar.TarEntryType]::Directory, "$relativePath/")
                $entry.Mode = $dirMode
                $tar.WriteEntry($entry)
                continue
            }

            $dataStream = [System.IO.File]::OpenRead($item.FullName)
            try {
                $entry = [System.Formats.Tar.PaxTarEntry]::new([System.Formats.Tar.TarEntryType]::RegularFile, $relativePath)
                $entry.DataStream = $dataStream
                $entry.Mode = if ($ExecutableFiles -contains $relativePath) { $dirMode } else { $fileMode }
                $entry.ModificationTime = $item.LastWriteTimeUtc
                $tar.WriteEntry($entry)
            } finally {
                $dataStream.Dispose()
            }
        }
    } finally {
        $tar.Dispose()
        $gzip.Dispose()
        $fileStream.Dispose()
    }
}

Write-Host "=== WinWhisperServer Release $Version ($($runtimes -join ', ')) ===" -ForegroundColor Cyan

# =============================================================================
# STEP 1: Smoke Tests (Windows build only, the Linux build cannot run here)
# =============================================================================
if (-not $SkipTests) {
    Write-Host "`n=== Running Smoke Tests (win-x64) ===" -ForegroundColor Cyan

    # Clean test directory
    if (Test-Path $testDir) {
        Remove-Item -Recurse -Force $testDir
    }

    Write-Host "Publishing test build..."
    Publish-Runtime -Runtime "win-x64" -OutputDir $testDir

    Write-Host "`nTest 1: Normal startup..."
    Test-ServerStartup -Name "Server started and responded" -WorkingDirectory (Get-Location).Path

    # Services run from system32, not from the executable's folder
    Write-Host "`nTest 2: Windows Service simulation..."
    Test-ServerStartup -Name "Server started from system32" -WorkingDirectory "C:\Windows\System32"

    # Cleanup test directory
    Start-Sleep -Seconds 1  # Extra safety margin
    Remove-Item -Recurse -Force $testDir

    Write-Host "`n=== All Tests Passed ===" -ForegroundColor Green
}

# =============================================================================
# STEP 2: Clean Publish Directory
# =============================================================================
Write-Host "`n=== Preparing Publish Directory ===" -ForegroundColor Cyan

if (Test-Path $publishRoot) {
    Write-Host "Cleaning existing publish directory..."
    Remove-Item -Recurse -Force $publishRoot
}

# =============================================================================
# STEP 3: Publish all runtimes
# =============================================================================
foreach ($runtime in $runtimes) {
    Write-Host "`n=== Publishing Release Build ($runtime) ===" -ForegroundColor Cyan

    $publishDir = "$publishRoot/$runtime"
    Publish-Runtime -Runtime $runtime -OutputDir $publishDir

    # Ensure wwwroot is present (should be automatic, but verify)
    if (-not (Test-Path "$publishDir/wwwroot")) {
        Write-Host "WARN: wwwroot missing, copying manually..." -ForegroundColor Yellow
        Copy-Item -Recurse "wwwroot" "$publishDir/wwwroot"
    }

    # Create whisper placeholder
    if (-not (Test-Path "$publishDir/whisper")) {
        New-Item -ItemType Directory -Path "$publishDir/whisper" | Out-Null
        Write-Host "Created empty whisper/ directory"
    }

    Write-Host "Published: $publishDir" -ForegroundColor Green
}

# =============================================================================
# STEP 4: Create archives + checksums (optional)
# =============================================================================
$archives = @()

# All files of one release are grouped in their own folder, e.g. releases/v1.12.0/
$releaseDir = "$releasesDir/v$Version"

if ($CreateArchives) {
    Write-Host "`n=== Creating Release Archives ===" -ForegroundColor Cyan

    # Start from an empty folder, so no files from an earlier run of the same version remain
    if (Test-Path $releaseDir) {
        Write-Host "Cleaning existing $releaseDir..."
        Remove-Item -Recurse -Force $releaseDir
    }
    New-Item -ItemType Directory -Path $releaseDir -Force | Out-Null

    foreach ($runtime in $runtimes) {
        # Target platform of the build.
        $targetsLinux = $runtime -like "linux-*"
        $extension = if ($targetsLinux) { "tar.gz" } else { "zip" }
        $archivePath = "$releaseDir/WinWhisperServer_v${Version}_$runtime.$extension"

        # Stage a copy without whisper contents and logs
        $tempDir = "./temp-release"
        if (Test-Path $tempDir) { Remove-Item -Recurse -Force $tempDir }

        Copy-Item -Recurse "$publishRoot/$runtime" $tempDir
        Get-ChildItem "$tempDir/whisper" -ErrorAction SilentlyContinue | Remove-Item -Recurse -Force
        Remove-Item -Recurse -Force "$tempDir/logs" -ErrorAction SilentlyContinue

        if ($targetsLinux) {
            New-TarGzArchive -SourceDir $tempDir -DestinationPath $archivePath -ExecutableFiles $linuxExecutables
        } else {
            Compress-Archive -Path "$tempDir/*" -DestinationPath $archivePath
        }

        Remove-Item -Recurse -Force $tempDir

        $archives += $archivePath
        Write-Host "Created: $archivePath" -ForegroundColor Green
    }

    # Checksums in sha256sum format, verifiable on Linux with: sha256sum -c <file>
    # Written with LF line endings, sha256sum would otherwise treat the CR as part of the file name
    $checksumPath = "$releaseDir/WinWhisperServer_v${Version}_SHA256SUMS.txt"
    $checksumLines = $archives | ForEach-Object {
        "$((Get-FileHash $_ -Algorithm SHA256).Hash.ToLowerInvariant())  $(Split-Path $_ -Leaf)"
    }
    [System.IO.File]::WriteAllText((Join-Path (Get-Location) $checksumPath), ($checksumLines -join "`n") + "`n")

    Write-Host "Created: $checksumPath" -ForegroundColor Green
}

# =============================================================================
# Done
# =============================================================================
Write-Host "`n=== Release $Version Ready ===" -ForegroundColor Green

foreach ($runtime in $runtimes) {
    Write-Host "Location ($runtime): $publishRoot/$runtime"
}

if ($CreateArchives) {
    $releaseFiles = $archives + $checksumPath

    Write-Host "Release files ($releaseDir):"
    $releaseFiles | ForEach-Object { Write-Host "  $(Split-Path $_ -Leaf)" }
}

Write-Host "`nNext steps:"
Write-Host "  1. Test the published builds manually if needed (Linux build was not smoke-tested)"
Write-Host "  2. Commit and tag: git tag v$Version && git push --tags"

if ($CreateArchives) {
    Write-Host "  3. Create GitHub release and upload all files from $releaseDir, or as draft via GitHub CLI:"
    Write-Host "     gh release create v$Version $($releaseFiles -join ' ') --draft"
} else {
    Write-Host "  3. Create GitHub release (run again with -CreateArchives to build the release files)"
}

# WinWhisperServer

A Windows web server for speech-to-text transcription, powered by [Faster Whisper XXL](https://github.com/Purfview/whisper-standalone-win). Upload audio files through a simple browser interface and receive transcriptions in multiple format.

## Features

- Drag & drop file upload
- Real-time progress tracking
- Download results in multiple formats (SRT, TXT, JSON, VTT, LRC, TSV, TEXT)
- Background job processing with FIFO queue
- Audio normalization to fix broken/malformed audio files before transcription
- Warnings when the audio processor reports issues with a file
- Usage statistics page (job counts, transcribed hours, processing speed) with CSV export
- Can run as Windows Service or as systemd service on Linux

---

## Quick Start (No Installation Required)

For users who just want to run the application without installing .NET SDK.

### 1. Download Faster Whisper XXL

Download the latest release from:
https://github.com/Purfview/whisper-standalone-win/releases

Extract it and note the location.

### 2. Set Up the Application

```
publish/
├── WinWhisperServer.exe
├── wwwroot/
│   ├── index.html
│   ├── index.js
│   ├── index.css
│   ├── favicon.svg
│   ├── analytics/
│   │   ├── index.html
│   │   ├── index.js
│   │   └── index.css
│   ├── shared/
│   │   ├── common.js
│   │   └── base.css
│   └── lib/
│       └── material-icons/
│           ├── material-icons.css
│           └── fonts/
│               └── material-icons.woff2
└── whisper/                              ← Create this folder if necessary
    ├── faster-whisper-xxl.exe            ← Copy from downloaded release
    └── ... (all other files from the release)
```

Copy the **entire contents** of the Faster Whisper XXL release into the `/whisper` folder.

### 3. Run the Application

Double-click `WinWhisperServer.exe` or run from command line:

```bash
cd publish
WinWhisperServer.exe
```

### 4. Open in Browser

Navigate to: **http://localhost:5162**

---

## Network Access (Intranet)

To make the application accessible to other computers on your network:

### Option A: Command Line

```bash
WinWhisperServer.exe --urls "http://0.0.0.0:5162"
```

### Option B: Environment Variable

Set `ASPNETCORE_URLS` before running:

```bash
set ASPNETCORE_URLS=http://0.0.0.0:5162
WinWhisperServer.exe
```

### Firewall

Make sure Windows Firewall allows incoming connections on port 5162.

Users on your network can then access the app at:
`http://<server-ip>:5162`
(e.g., `http://192.168.1.50:5162`)

---

## Running as Windows Service

For production deployment, you can install the application as a Windows Service that starts automatically with Windows.

### Install (Run Command Prompt as Administrator)
```bash
sc create WhisperService binPath="C:\WhisperApp\WinWhisperServer.exe --urls http://0.0.0.0:5162" start=auto
sc start WhisperService
```

Replace `C:\WhisperApp\` with your actual installation path.

### Manage the Service
```bash
sc stop WhisperService       # Stop the service
sc start WhisperService      # Start the service
sc delete WhisperService     # Uninstall completely
```

Or use the Services GUI: Press `Win+R`, type `services.msc`, find "WhisperService".

### View Logs

When running as a service, logs are written to the `logs/` folder and optionally to the Windows Event Log (see Logging section).

---

## Running on Linux

The application also runs on Linux (x64) as a systemd service. Transcription works on CPU; a GPU is optional.

### Requirements

- **Faster Whisper XXL, Linux build** in the `whisper/` folder (the Windows `.exe` does not run on Linux). Make it executable: `chmod +x whisper/faster-whisper-xxl`
- **ffmpeg** from the package manager, e.g. `sudo apt install ffmpeg`
- **libicu**, usually preinstalled (e.g. `sudo apt install libicu74` on Ubuntu 24.04)
- No .NET installation needed when using the self-contained build

### Build

The release script builds the Linux version together with the Windows version (see [Release Script](#release-script)) and produces `WinWhisperServer_v<version>_linux-x64.tar.gz`. To build it manually:

```bash
dotnet publish WinWhisperServer.csproj -c Release -r linux-x64 --self-contained true -p:PublishSingleFile=true -o ./publish/linux-x64
```

### Configuration

The Linux executable has no `.exe` extension. The release script already adjusts this in the Linux build's `appsettings.json`; for manual builds, set it yourself:
```json
"Whisper": {
  "ExecutablePath": "whisper/faster-whisper-xxl",
  "FfmpegPath": ""
}
```

An empty `FfmpegPath` uses the system `ffmpeg` from `PATH`.

Logging works as on Windows: log files are written to `logs/`. Instead of the Windows Event Log, the `SerilogLinux` section writes to the console, which systemd stores in its journal (see [Logging](#logging)).

### Install as systemd Service

```bash
# Service user and installation folder
sudo useradd --system --no-create-home --shell /usr/sbin/nologin winwhisper
sudo mkdir -p /opt/winwhisperserver
sudo tar -xzf WinWhisperServer_v<version>_linux-x64.tar.gz -C /opt/winwhisperserver
sudo chown -R winwhisper:winwhisper /opt/winwhisperserver

# Service
sudo cp deploy/winwhisperserver.service /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now winwhisperserver
```

### Manage the Service

```bash
sudo systemctl status winwhisperserver    # Status
sudo systemctl restart winwhisperserver   # Restart (e.g. after changing appsettings.json)
sudo systemctl stop winwhisperserver      # Stop
journalctl -u winwhisperserver -f         # Live log output (journal)
```

### CPU Usage

Transcription on CPU uses all available cores. So that other services on the same server are not slowed down, the service unit lowers its priority:

| Setting | Effect |
|---------|--------|
| `CPUWeight=20` | Under load, other services (default weight 100) get CPU time first. No effect while the server is idle |
| `Nice=10` | Lower process priority, same idea at process level |
| `CPUQuota=200%` | Optional hard limit (here: at most two cores), applies even when the server is idle. Commented out by default |

After changing the unit file: `sudo systemctl daemon-reload && sudo systemctl restart winwhisperserver`. Keep `Jobs:MaxConcurrent` at 1 on CPU-only servers; parallel jobs compete for the same cores.

### Behind an Existing Web Server

The service unit binds to `127.0.0.1:5162`, so it is only reachable through a reverse proxy. `deploy/nginx-winwhisperserver.conf` contains an example for nginx. Keep the proxy's upload limit (`client_max_body_size` for nginx, `LimitRequestBody` for Apache) at least as high as `MaxFileSizeMB`, otherwise large uploads are rejected by the proxy before they reach the application.

---

## Folder Structure

```
WinWhisperServer/
├── publish/                    # Ready-to-run application
│   ├── WinWhisperServer.exe
│   ├── wwwroot/
│   │   ├── index.html
│   │   ├── index.js
│   │   ├── index.css
│   │   ├── favicon.svg
│   │   ├── analytics/
│   │   │   ├── index.html
│   │   │   ├── index.js
│   │   │   └── index.css
│   │   ├── shared/
│   │   │   ├── common.js
│   │   │   └── base.css
│   │   └── lib/
│   │       └── material-icons/
│   │           ├── material-icons.css
│   │           └── fonts/
│   │               └── material-icons.woff2
│   └── whisper/                # Add Faster Whisper here
├── wwwroot/                    # Frontend source files
├── uploads/                    # Temporary upload directory (auto-created)
├── stats/                      # Usage statistics (auto-created, keep when updating)
├── logs/                       # Log directory
├── whisper/                    # Development: Faster Whisper location
├── Program.cs                  # Backend: host setup, endpoints, job processing
├── JobStats.cs                 # Usage statistics store and aggregation
├── appsettings.json            # Config file
├── WinWhisperServer.csproj
└── README.md
```

---

## Configuration

Edit `appsettings.json` to customize:
```json
{
  "Whisper": {
    "ExecutablePath": "whisper/faster-whisper-xxl.exe",
    "Model": "medium",
    "Language": "",
    "AdditionalArguments": "",
    "OutputFormats": ["json", "srt"],
    "NormalizeAudio": true,
    "NormalizeOutputExtension": "wav",
    "FfmpegPath": "",
    "FfmpegArguments": "-y -i \"{input}\" -ar 16000 -ac 1 \"{output}\""
  },
  "Jobs": {
    "MaxConcurrent": 1,
    "CompletedJobRetentionMinutes": 10,
    "OrphanedMaxAgeMinutes": 30
  },
  "Upload": {
    "MaxFileSizeMB": 30,
    "AllowedExtensions": [".wav", ".mp3", ".m4a", ".flac", ".ogg"]
  }
}
```

| Setting | Description |
|---------|-------------|
| `ExecutablePath` | Path to the executable |
| `Model` | tiny, base, small, medium, large-v2 |
| `Language` | Empty for auto-detect, or: en, de, fr, etc. |
| `AdditionalArguments` | Any other arguments to pass to the executable |
| `OutputFormats` | List of formats to generate: srt, txt, json, vtt, lrc, tsv, text |
| `NormalizeAudio` | Re-process audio through ffmpeg before transcription. Fixes broken headers from some recording devices. Default: true |
| `NormalizeOutputExtension` | Output format for normalized audio. Only change this if you also change `FfmpegArguments` to produce a different format. Default: wav |
| `FfmpegPath` | Path to ffmpeg. Empty: `ffmpeg.exe` next to the Whisper executable on Windows, system `ffmpeg` from `PATH` on Linux. A bare name is looked up in `PATH`, other paths are relative to the application folder. Default: empty |
| `FfmpegArguments` | ffmpeg command arguments. `{input}` and `{output}` are replaced at runtime. Default re-encodes to 16kHz mono WAV, which is Whisper's native format |
| `MaxConcurrent` | Number of parallel transcriptions |
| `CompletedJobRetentionMinutes` | How long to keep job results available after completion. Default: 10 |
| `OrphanedMaxAgeMinutes` | On startup, delete upload directories older than this. Default: 30 |
| `MaxFileSizeMB` | Maximum upload size in MB. Default: 30 |
| `AllowedExtensions` | Accepted upload file extensions, e.g. `[".wav", ".mp3"]`. Case-insensitive, leading dot optional. Empty list allows all types. Other files are rejected with HTTP 400 |

### Whisper Model Options

| Model | Speed | Accuracy | VRAM |
|-------|-------|----------|------|
| tiny | Fastest | Low | ~1 GB |
| base | Fast | Medium | ~1 GB |
| small | Medium | Good | ~2 GB |
| medium | Slow | High | ~5 GB |
| large-v2 | Slowest | Highest | ~10 GB |

---

## Logging

WinWhisperServer uses Serilog for structured logging with multiple output destinations.

### Initial Setup (EventLog)

To enable Windows Event Log logging, register the source once (requires Administrator PowerShell):
```powershell
New-EventLog -LogName Application -Source "WinWhisperServer"
```

### Platform-specific Sinks

Sinks that only exist on one platform are configured in their own sections of `appsettings.json`, with the same structure as `Serilog`. The `Serilog` section applies everywhere; in addition, only the section for the current platform is read, so the same configuration file works on Windows and Linux:

| Section | Read on | Default content |
|---------|---------|-----------------|
| `SerilogWindows` | Windows | Event Log (`JobStarted`, `JobFailed`) |
| `SerilogLinux` | Linux | Console output, stored by systemd in the journal (`journalctl -u winwhisperserver`) |

### Configuration

Configure logging in `appsettings.json`:
```json
{
  "Serilog": {
    "Using": [
      "Serilog.Sinks.File",
      "Serilog.Expressions"
    ],
    "MinimumLevel": {
      "Default": "Information",
      "Override": {
        "Microsoft": "Warning"
      }
    },
    "WriteTo": [
      {
        "Name": "File",
        "Args": {
          "path": "logs/general-.log",
          "rollingInterval": "Day",
          "retainedFileCountLimit": 14
        }
      }
    ]
  }
}
```

### Log Destinations

| Sink | Location | Default Content |
|------|----------|-----------------|
| File (general) | `logs/general-.log` | All application logs |
| File (jobs) | `logs/jobs-.log` | Job events only (optional) |
| EventLog | Event Viewer → Application (Windows) | Configurable (optional) |
| Journal | `journalctl -u winwhisperserver` (Linux) | All application logs from Information |
| Console | Terminal window | Not enabled by default |

### Event Types

Job-related logs include an `EventType` property for filtering:

| EventType | Description |
|-----------|-------------|
| `JobQueued` | File uploaded and queued |
| `JobStarted` | Processing began |
| `JobCompleted` | Transcription finished successfully |
| `JobFailed` | Transcription failed |
| `JobCleanedUp` | Temporary files deleted |
| `JobSummary` | Final status summary including duration and output formats |
| `Normalize` | ffmpeg normalization step (success or failure) |
| `WhisperStderr` | Raw stderr output from faster-whisper-xxl, if any |

### Advanced: Filtered Logging

To write specific events to separate destinations, use sub-loggers:
```json
{
  "Name": "Logger",
  "Args": {
    "configureLogger": {
      "Filter": [
        {
          "Name": "ByIncludingOnly",
          "Args": {
            "expression": "@Properties['EventType'] like 'Job%'"
          }
        }
      ],
      "WriteTo": [
        {
          "Name": "File",
          "Args": {
            "path": "logs/jobs-.log",
            "rollingInterval": "Day"
          }
        }
      ]
    }
  }
}
```

### Enable Console Logging

For interactive debugging, add to the `Using` and `WriteTo` arrays:
```json
{
  "Serilog": {
    "Using": [
      "Serilog.Sinks.Console",
      ...
    ],
    "WriteTo": [
      { "Name": "Console" },
      ...
    ]
  }
}
```

### View Logs

- **File logs:** Check the `logs/` folder
- **Event Viewer:** `Win+R` → `eventvwr.msc` → Windows Logs → Application → Filter by "WinWhisperServer"

---

## Usage Analytics

The statistics page is linked from the transcription page and available at `/analytics`. It shows the current queue, summary figures for the last 7, 30 or 90 days, a per-day chart and a comparison with the complete history, and refreshes every 30 seconds while open.

The CSV button downloads the figures shown: the summary for the selected period and for the complete history, followed by one row per day. Field separator and decimal mark follow the browser language, so that Excel opens the file correctly with German regional settings as well.

The page reads its data from `GET /api/analytics`, which returns aggregated usage figures: number of jobs, transcribed audio hours, average audio length, processing time and queue wait. The optional `days` parameter sets the window of the `recent` section (default 30, maximum 366); `allTime` always covers the complete recorded history.

Each finished job appends one line to `stats/job-stats.jsonl`. The file is deliberately kept separate from the log files: it is not subject to the 14-day log retention and does not depend on the Serilog configuration. It contains no file names and no transcript content, only job ID, status, file extension and size, timestamps and audio length. The `stats/` folder must be preserved when the application is updated; deleting it resets the statistics.

```json
{
  "generatedAt": "2026-11-24T11:02:14+01:00",
  "serverStartedAt": "2026-11-20T07:58:03+01:00",
  "current": { "queued": 1, "processing": 1 },
  "trackingSince": "2026-11-02T09:12:40+01:00",
  "allTime": {
    "jobs": 42,
    "completed": 41,
    "failed": 1,
    "completedWithWarnings": 2,
    "totalAudioHours": 9.35,
    "averageAudioLength": "00:13:41",
    "longestAudio": "01:02:10",
    "totalProcessingHours": 9.51,
    "averageProcessingTime": "00:13:55",
    "realtimeFactor": 1.02,
    "averageQueueWait": "00:04:12",
    "longestQueueWait": "00:31:05"
  },
  "recent": {
    "days": 30,
    "summary": { "...": "same fields as allTime" },
    "perDay": [
      { "date": "2026-10-24", "jobs": 7, "failed": 0, "audioMinutes": 96.4, "processingMinutes": 99.1 }
    ]
  }
}
```

| Field | Meaning |
|-------|---------|
| `current` | Jobs currently waiting in the queue and in processing |
| `trackingSince` | Upload time of the oldest recorded job |
| `realtimeFactor` | Total processing time divided by total audio length of completed jobs. `1.0` means a 10-minute recording takes 10 minutes, `0.1` means it takes 1 minute. Includes normalization and model loading |
| `averageQueueWait` | Time between upload and start of processing |
| `perDay` | Jobs and transcribed audio minutes per calendar day (server time), including days without jobs |

Audio length is taken from the ffmpeg output during normalization and is therefore only available with `NormalizeAudio` enabled; without it, all audio-based figures remain empty. Durations use the format `hh:mm:ss`, or `d.hh:mm:ss` beyond 24 hours. Jobs processed before this feature was installed are not included.

---

## Development Setup

For developers who want to modify the application.

### Prerequisites

- [.NET 10 SDK](https://dotnet.microsoft.com/download) (or current version used)
- Faster Whisper XXL in `/whisper` folder

### Run in Development Mode
```bash
dotnet run
```

Access at: http://localhost:5162

### Build Self-Contained Executable
```bash
dotnet publish -c Release -r win-x64 --self-contained true -p:PublishSingleFile=true -o ./publish
```

This creates a standalone `.exe` that includes the .NET runtime. Users don't need .NET installed. For Linux, use `-r linux-x64` (see [Running on Linux](#running-on-linux)).

### Release Script

The `scripts/publish-release.ps1` script automates testing and publishing. Every release is built for Windows (`win-x64`) and Linux (`linux-x64`) from the same commit. It requires [PowerShell 7](https://learn.microsoft.com/powershell/scripting/install/installing-powershell-on-windows) (`pwsh`), because the Linux archive is written with Unix file permissions.
```powershell
# First time only: allow local scripts
Set-ExecutionPolicy -ExecutionPolicy RemoteSigned -Scope CurrentUser

# Create release with smoke tests
pwsh ./scripts/publish-release.ps1 -Version "1.8.0"

# Create release with archives for GitHub (-CreateZip still works as an alias)
pwsh ./scripts/publish-release.ps1 -Version "1.8.0" -CreateArchives

# Skip tests (not recommended)
pwsh ./scripts/publish-release.ps1 -Version "1.8.0" -SkipTests
```

The script:
- Runs smoke tests on the Windows build (normal startup + Windows Service simulation). The Linux build cannot be started on Windows and is not smoke-tested
- Publishes clean builds to `publish/win-x64/` and `publish/linux-x64/`
- Sets `ExecutablePath` in the Linux build's `appsettings.json` to the name without `.exe`
- Creates an empty `whisper/` placeholder
- Optionally creates the release files in `releases/v<version>/`: a `.zip` for Windows, a `.tar.gz` for Linux (main executable marked as executable) and a `SHA256SUMS.txt` with checksums

---

## Troubleshooting

### "Das System kann die angegebene Datei nicht finden"
The `whisper/faster-whisper-xxl.exe` is missing. Make sure you copied Faster Whisper into the correct folder.

## Transcription stops before the end of the file
Some voice recorders write malformed audio headers, causing faster-whisper to underestimate the file length and stop early. Enable `NormalizeAudio` in `appsettings.json` (default: true) to have ffmpeg re-encode the file before transcription, which resolves this. If the issue persists, the result panel will show a warning with technical details from the audio processor.

### First run is slow
Whisper downloads the model on first use. This can take a few minutes depending on model size and internet speed.

### Windows SmartScreen warning
On first run, Windows may block the executable. Run faster-whisper-xxl manually and click "More info" → "Run anyway".

### Port already in use
Another application is using port 5162. Either stop that application or use a different port:
```bash
WinWhisperServer.exe --urls "http://0.0.0.0:8080"
```

---

## API Endpoints

| Method | Endpoint | Description |
|--------|----------|-------------|
| GET | `/` | Transcription page |
| GET | `/analytics` | Usage statistics page |
| GET | `/api/status/{jobId}` | Get job status and results |
| GET | `/api/settings` | Returns configured output formats, upload limit and allowed file extensions |
| GET | `/api/analytics?days=30` | Usage statistics, see [Usage Analytics](#usage-analytics) |
| POST | `/api/upload` | Upload audio file, returns job ID |

### Example: Upload via curl

```bash
curl -X POST -F "file=@audio.wav" http://localhost:5162/api/upload
# Returns: {"jobId": "abc123", "status": "queued", "queuePosition": 0}

curl http://localhost:5162/api/status/abc123
# Returns: {"status": "complete", "outputs": {"srt": "...", "txt": "..."}, "duration": "0:00:42.000", "warnings": null, ...}
```

---

## Tech Stack

- **Backend:** ASP.NET Core (.NET 10, Minimal API)
- **Frontend:** Vanilla HTML/CSS/JavaScript
- **Transcription:** Faster Whisper XXL (standalone)
- **Icons:** Material Icons (self-hosted, no external requests)

---

## License

This project is provided as-is for internal use.

Faster Whisper XXL has its own license - see: https://github.com/Purfview/whisper-standalone-win

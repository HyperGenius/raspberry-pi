<#
.SYNOPSIS
Tops up the Raspberry Pi library from the archive of encoded files (SFTPGo REST API), a few unwatched files per show.

.DESCRIPTION
UPLOAD_SOURCE_DIR has one folder per show. For each of them, uploads *.mp4 / *.mkv (UPLOAD_EXTENSIONS), oldest first (the yyyyMMdd at the
start of the name), until the Pi has UPLOAD_MAX_UNWATCHED unwatched files of that show. Files in subfolders of a show (for example one per
year) are not uploaded unless UPLOAD_INCLUDE_SUBFOLDERS is 1; then they go directly into the folder of the show on the Pi. Files directly in
UPLOAD_SOURCE_DIR are ignored.

What was watched and how much space is left comes from a JSON file that the Pi writes every hour (plex-library-status in roles/plex).
A file on the Pi that is not listed there as watched counts as unwatched. If the JSON cannot be read or is older than
UPLOAD_STATUS_MAX_AGE_HOURS, nothing is uploaded. The run stops at the first file that would leave less than UPLOAD_MIN_FREE_PERCENT free.
Nothing is ever deleted: a show that is already over the limit just gets no new files.

The Pi deletes what has been watched (plex-cleanup in roles/plex), so this script must never decide from the Pi's contents whether
a file still has to go there. It keeps its own ledger instead: <data dir>\uploaded.txt holds "show/file name|size" of every
file that was uploaded and verified. A file in the ledger is never uploaded again, even if it is gone from the Pi. Delete a
line to upload that file again.

A file is verified by listing the remote folder after the upload: the name must be there with the same size. A file that is
already on the Pi with the same name and size is recorded without uploading. The same name with another size is a failure
(the encoder user may not overwrite).

Files modified less than -MinAgeMinutes ago are skipped (they may still be being written); they go with the next run.

Settings come from environment variables. If .env.ps1 exists in the repository root it is loaded first.
If a value contains Japanese, save .env.ps1 as UTF-8 with BOM (Windows PowerShell 5.1 reads it as ANSI otherwise).

  SFTPGO_BASE_URL              required  e.g. http://192.168.10.55:8080
  SFTPGO_USER                  required  needs "upload" and "create_dirs" on SFTPGO_UPLOAD_DIR and "download" on the status file (encoder)
  SFTPGO_PASSWORD              required
  UPLOAD_SOURCE_DIR            required  the archive, one folder per show
  SFTPGO_UPLOAD_DIR            optional  default /encoded
  UPLOAD_EXTENSIONS            optional  comma separated, default .mp4,.mkv
  UPLOAD_MAX_UNWATCHED         optional  unwatched files per show, default 10
  UPLOAD_MIN_FREE_PERCENT      optional  free space to keep on the disk of the library, default 15
  UPLOAD_INCLUDE_SUBFOLDERS    optional  1 = also upload the files in subfolders of a show, 0 = do not (default)
  UPLOAD_STATUS_PATH           optional  default /status/library-status.json
  UPLOAD_STATUS_MAX_AGE_HOURS  optional  default 3
  UPLOAD_EXCLUDE_FILE          optional  default windows\library\exclude.txt (see exclude.txt.example; no file = nothing excluded)
  UPLOAD_ENCODED_DATA_DIR      optional  where the log and the ledger go (default %ProgramData%\UploadEncoded)

Each run appends to <data dir>\logs\upload-YYYYMMDD.log (files older than 30 days are deleted).
Nothing is written or uploaded with -WhatIf.

.PARAMETER MinAgeMinutes
Skip files modified within this many minutes (default 10). Sleep-Computer.ps1 passes 0 because the encode queue is empty.

Exit code: 0 on success (including "nothing to do" and "not enough space"), 1 on a configuration or authentication error, when the
status of the Pi is missing or stale, or when any file failed.
#>
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [int]$MinAgeMinutes = 10
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'  # Invoke-WebRequest is slow with the progress bar on Windows PowerShell 5.1

$envFile = Join-Path $PSScriptRoot '..\.env.ps1'
if (Test-Path -LiteralPath $envFile) { . $envFile }

$script:uploaded = 0
$script:alreadyThere = 0
$script:excluded = 0
$script:skippedRecent = 0
$script:failed = 0
$script:bytesUploaded = [int64]0

# ---- log ----
function Get-Setting([string]$name, [string]$default) {
    $v = [Environment]::GetEnvironmentVariable($name)
    if ($v) { return $v } else { return $default }
}
$dataDir = Get-Setting 'UPLOAD_ENCODED_DATA_DIR' (Join-Path $env:ProgramData 'UploadEncoded')
$dataDir = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($dataDir)
$logDir = Join-Path $dataDir 'logs'
$ledgerFile = Join-Path $dataDir 'uploaded.txt'
$logRetentionDays = 30
$script:logFile = $null
$utf8 = New-Object System.Text.UTF8Encoding $false

if (-not $WhatIfPreference) {
    try {
        [IO.Directory]::CreateDirectory($logDir) | Out-Null
        $script:logFile = Join-Path $logDir ('upload-{0}.log' -f (Get-Date -Format 'yyyyMMdd'))
        Get-ChildItem -LiteralPath $logDir -Filter 'upload-*.log' -File |
            Where-Object { $_.LastWriteTime -lt (Get-Date).AddDays(-$logRetentionDays) } |
            Remove-Item -Force -Confirm:$false -ErrorAction SilentlyContinue
    } catch {
        $script:logFile = $null
        Write-Warning "Could not prepare the log folder $logDir (no log file will be written): $($_.Exception.Message)"
    }
}

# Writes to the console and appends "<ISO 8601 time> <LEVEL> <message>" to today's log file.
function Write-Log {
    param([string]$Message, [ValidateSet('INFO', 'WARN', 'ERROR')][string]$Level = 'INFO')
    switch ($Level) {
        'WARN'  { Write-Warning $Message }
        'ERROR' { Write-Error $Message -ErrorAction Continue }
        default { Write-Host $Message }
    }
    if ($script:logFile) {
        $line = '{0} {1} {2}' -f (Get-Date -Format 'yyyy-MM-ddTHH:mm:sszzz'), $Level, ($Message -replace '\r?\n', ' | ')
        try { [IO.File]::AppendAllText($script:logFile, $line + "`n", $utf8) } catch { }
    }
}

# Log the failure of a task that runs as SYSTEM, where nobody sees the console.
trap {
    Write-Log "Unexpected error: $($_.Exception.Message) at line $($_.InvocationInfo.ScriptLineNumber)" ERROR
    exit 1
}

Write-Log "Start: MinAgeMinutes=$MinAgeMinutes WhatIf=$([bool]$WhatIfPreference)"

# ---- settings ----
$missing = @('SFTPGO_BASE_URL', 'SFTPGO_USER', 'SFTPGO_PASSWORD', 'UPLOAD_SOURCE_DIR') |
    Where-Object { -not [Environment]::GetEnvironmentVariable($_) }
if ($missing) {
    Write-Log "Missing environment variables: $($missing -join ', ') (see .env.ps1.example)" ERROR
    exit 1
}
$baseUrl = $env:SFTPGO_BASE_URL.TrimEnd('/')
$remoteRoot = '/' + (Get-Setting 'SFTPGO_UPLOAD_DIR' '/encoded').Trim('/')
$sourceDir = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($env:UPLOAD_SOURCE_DIR)
$extensions = @((Get-Setting 'UPLOAD_EXTENSIONS' '.mp4,.mkv').Split(',') | ForEach-Object { $_.Trim().ToLowerInvariant() } | Where-Object { $_ })
if (-not (Test-Path -LiteralPath $sourceDir -PathType Container)) {
    Write-Log "Not found: the source folder: $sourceDir" ERROR
    exit 1
}
$statusPath = Get-Setting 'UPLOAD_STATUS_PATH' '/status/library-status.json'
$maxUnwatched = 0; $minFreePercent = 0.0; $statusMaxAgeHours = 0.0
$inv = [Globalization.CultureInfo]::InvariantCulture
if (-not [int]::TryParse((Get-Setting 'UPLOAD_MAX_UNWATCHED' '10'), [ref]$maxUnwatched) -or $maxUnwatched -lt 1 -or
    -not [double]::TryParse((Get-Setting 'UPLOAD_MIN_FREE_PERCENT' '15'), 'Float', $inv, [ref]$minFreePercent) -or -not ($minFreePercent -ge 0 -and $minFreePercent -lt 100) -or
    -not [double]::TryParse((Get-Setting 'UPLOAD_STATUS_MAX_AGE_HOURS' '3'), 'Float', $inv, [ref]$statusMaxAgeHours) -or -not ($statusMaxAgeHours -gt 0)) {
    Write-Log 'UPLOAD_MAX_UNWATCHED must be 1 or more, UPLOAD_MIN_FREE_PERCENT 0 to 99, UPLOAD_STATUS_MAX_AGE_HOURS more than 0' ERROR
    exit 1
}

$includeSubfolders = Get-Setting 'UPLOAD_INCLUDE_SUBFOLDERS' '0'
if ($includeSubfolders -notin '0', '1') {
    Write-Log 'UPLOAD_INCLUDE_SUBFOLDERS must be 0 or 1' ERROR
    exit 1
}

# ---- exclude list ----
# "show" excludes a whole folder, "show/text" the files of that show whose name contains the text. A list that was configured but is missing is an error.
$excludeFile = $env:UPLOAD_EXCLUDE_FILE
if ($excludeFile -and -not (Test-Path -LiteralPath $excludeFile -PathType Leaf)) {
    Write-Log "Not found: UPLOAD_EXCLUDE_FILE: $excludeFile" ERROR
    exit 1
}
if (-not $excludeFile) { $excludeFile = Join-Path $PSScriptRoot '..\windows\library\exclude.txt' }
$excludeShows = @{}
$excludeText = @{}
if (Test-Path -LiteralPath $excludeFile -PathType Leaf) {
    foreach ($l in [IO.File]::ReadAllLines($ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($excludeFile), $utf8)) {
        $l = $l.Trim()
        if (-not $l -or $l.StartsWith('#')) { continue }
        $show, $text = $l.Split([char[]]'/', 2)
        $show = $show.Trim()
        if (-not (Test-Path -LiteralPath (Join-Path $sourceDir $show) -PathType Container)) { Write-Log "Exclude list: no such folder in the source: $show" WARN }
        if ($text -and $text.Trim()) { $excludeText[$show] = @($excludeText[$show] | Where-Object { $_ }) + $text.Trim() } else { $excludeShows[$show] = $true }
    }
}

# ---- ledger ----
$done = @{}
if (Test-Path -LiteralPath $ledgerFile) {
    foreach ($l in [IO.File]::ReadAllLines($ledgerFile, $utf8)) {
        $p = $l.Split('|')
        if ($p.Count -ge 2) { $done["$($p[0])|$($p[1])"] = $true }
    }
}

# ---- SFTPGo ----
# The token is valid for 20 minutes, so renew it well before that.
$script:token = $null
$script:tokenTime = [datetime]::MinValue
$script:authFailed = $false
function Get-AuthHeader {
    if (((Get-Date) - $script:tokenTime).TotalMinutes -gt 10) {
        $basic = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes("$($env:SFTPGO_USER):$($env:SFTPGO_PASSWORD)"))
        try {
            $res = Invoke-RestMethod -Uri "$baseUrl/api/v2/user/token" -Headers @{ Authorization = "Basic $basic" }
        } catch {
            $script:authFailed = $true
            throw "Authentication failed (check SFTPGO_BASE_URL, SFTPGO_USER and SFTPGO_PASSWORD): $($_.Exception.Message)"
        }
        $script:token = $res.access_token
        $script:tokenTime = Get-Date
    }
    return @{ Authorization = "Bearer $script:token" }
}

# GET as UTF-8 text. Decoded here: SFTPGo sends no charset, so Invoke-RestMethod on Windows PowerShell 5.1 reads it as ISO-8859-1.
function Get-RemoteText([string]$uri) {
    $res = Invoke-WebRequest -Uri $uri -Headers (Get-AuthHeader) -UseBasicParsing
    return [Text.Encoding]::UTF8.GetString($res.RawContentStream.ToArray())
}

# Files under a remote folder, including subfolders: Path (relative to $path), Size, Modified. A folder that does not exist yet is empty.
function Get-RemoteFiles([string]$path, [string]$relative = '') {
    try {
        $entries = Get-RemoteText "$baseUrl/api/v2/user/dirs?path=$([uri]::EscapeDataString($path))" | ConvertFrom-Json
    } catch {
        $status = $null
        if ($_.Exception.Response) { $status = [int]$_.Exception.Response.StatusCode }
        if ($status -eq 404) { return }
        throw
    }
    foreach ($e in $entries) {
        if (([int64]$e.mode -band 2147483648) -ne 0) {
            Get-RemoteFiles "$path/$($e.name)" "$relative$($e.name)/"
        } else {
            [pscustomobject]@{ Path = "$relative$($e.name)"; Size = [int64]$e.size; Modified = ([datetime]$e.last_modified).ToUniversalTime() }
        }
    }
}

Add-Type -AssemblyName System.Net.Http
$script:http = New-Object System.Net.Http.HttpClient
$script:http.Timeout = [TimeSpan]::FromHours(12)

# Streams the file as the request body (it can be several GB). SFTPGo writes to a temporary name and renames when complete.
function Send-File([string]$localPath, [string]$remotePath) {
    Get-AuthHeader | Out-Null
    $uri = "$baseUrl/api/v2/user/files/upload?path=$([uri]::EscapeDataString($remotePath))&mkdir_parents=true"
    $stream = [IO.File]::Open($localPath, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)
    try {
        $req = New-Object System.Net.Http.HttpRequestMessage ([System.Net.Http.HttpMethod]::Post), $uri
        $req.Headers.Authorization = New-Object System.Net.Http.Headers.AuthenticationHeaderValue 'Bearer', $script:token
        $req.Content = New-Object System.Net.Http.StreamContent $stream
        $req.Content.Headers.ContentType = New-Object System.Net.Http.Headers.MediaTypeHeaderValue 'application/octet-stream'
        $resp = $script:http.SendAsync($req).GetAwaiter().GetResult()
        try {
            if (-not $resp.IsSuccessStatusCode) {
                $body = $resp.Content.ReadAsStringAsync().GetAwaiter().GetResult()
                throw "HTTP $([int]$resp.StatusCode): $body"
            }
        } finally { $resp.Dispose() }
    } finally {
        $stream.Dispose()
    }
}

try {
    # ---- status of the library, written by the Pi ----
    try {
        $status = Get-RemoteText "$baseUrl/api/v2/user/files?path=$([uri]::EscapeDataString($statusPath))" | ConvertFrom-Json
    } catch {
        throw "Could not read $statusPath, so nothing is uploaded: $($_.Exception.Message)"
    }
    if (-not $status.generated_at -or -not $status.total_bytes -or $null -eq $status.free_bytes -or $null -eq $status.watched) {
        throw "$statusPath is incomplete, so nothing is uploaded"
    }
    $generatedAt = ([datetime]'1970-01-01').AddSeconds([double]$status.generated_at)  # UTC
    $ageHours = ([datetime]::UtcNow - $generatedAt).TotalHours
    if ($ageHours -gt $statusMaxAgeHours -or $ageHours -lt -0.25) {
        throw ('{0} is {1:N1} hours old (limit {2}), so nothing is uploaded. Check plex-library-status on the Pi' -f $statusPath, $ageHours, $statusMaxAgeHours)
    }
    $watched = @{}
    foreach ($w in $status.watched) { $watched[[string]$w] = $true }
    $free = [int64]$status.free_bytes
    $reserve = [int64]([double]$status.total_bytes * $minFreePercent / 100)

    # ---- what is on the Pi and what could go there ----
    $cutoff = (Get-Date).AddMinutes(-$MinAgeMinutes)
    $plans = @()
    foreach ($d in (Get-ChildItem -LiteralPath $sourceDir -Directory | Sort-Object Name)) {
        $show = $d.Name
        $showExcluded = $excludeShows.ContainsKey($show)
        $remote = @{}
        $unwatched = 0
        foreach ($r in (Get-RemoteFiles "$remoteRoot/$show")) {
            $remote[$r.Path] = $r.Size
            if ($r.Modified -gt $generatedAt) { $free -= $r.Size }  # uploaded after the Pi measured the free space
            if ($extensions -contains [IO.Path]::GetExtension($r.Path).ToLowerInvariant() -and -not $watched.ContainsKey("$show/$($r.Path)")) { $unwatched++ }
        }

        # Excluded shows and subfolders are listed too, so that what is already on the Pi gets recorded; whether they are uploaded is decided below.
        # Names start with yyyyMMdd, so the oldest comes first; names without a date go last.
        $files = @(Get-ChildItem -LiteralPath $d.FullName -File -Recurse | Where-Object { $extensions -contains $_.Extension.ToLowerInvariant() } |
            Sort-Object @{ Expression = { if ($_.Name -match '^\d{8}') { $Matches[0] } else { '99999999' } } }, Name)
        $candidates = @()
        foreach ($f in $files) {
            $rel = "$show/$($f.Name)"
            $id = "$rel|$($f.Length)"
            if ($remote.ContainsKey($f.Name) -and $remote[$f.Name] -eq $f.Length -and -not $done.ContainsKey($id)) {
                # Record it even if the show is full or excluded: it must not come back after the Pi has deleted it.
                if ($PSCmdlet.ShouldProcess("$remoteRoot/$rel", 'Record (already on the Pi with the same size)')) {
                    Write-Log "Already on the Pi: $remoteRoot/$rel"
                    [IO.File]::AppendAllText($ledgerFile, "$id`n", $utf8)
                }
                $script:alreadyThere++
                $done[$id] = $true
            }
            if ($done.ContainsKey($id)) { continue }
            if ($showExcluded) { continue }
            if ($includeSubfolders -eq '0' -and $f.DirectoryName -ne $d.FullName) { continue }
            $skip = $false
            foreach ($text in $excludeText[$show]) { if ($f.Name.IndexOf($text, [StringComparison]::OrdinalIgnoreCase) -ge 0) { $skip = $true } }
            if ($skip) { $script:excluded++; continue }
            if ($f.LastWriteTime -gt $cutoff) {
                Write-Log "Skipping (modified in the last $MinAgeMinutes minutes, still being written?): $rel"
                $script:skippedRecent++
                continue
            }
            $candidates += $f
        }
        if ($showExcluded) { Write-Log "Excluded: $show"; $script:excluded++; continue }
        Write-Log "${show}: $unwatched unwatched on the Pi (limit $maxUnwatched), $($candidates.Count) not sent yet"
        $plans += [pscustomobject]@{ Show = $show; Remote = $remote; Unwatched = $unwatched; Candidates = $candidates }
    }
    Write-Log ('Free on the Pi: {0:N1} GB, keeping {1:N1} GB' -f ($free / 1GB), ($reserve / 1GB))

    # ---- upload ----
    $full = $false
    foreach ($plan in $plans) {
        foreach ($f in $plan.Candidates) {
            if ($plan.Unwatched -ge $maxUnwatched) { break }
            $rel = "$($plan.Show)/$($f.Name)"
            $id = "$rel|$($f.Length)"
            if ($done.ContainsKey($id)) { continue }  # the same file twice in the source
            $remotePath = "$remoteRoot/$rel"
            if ($plan.Remote.ContainsKey($f.Name)) {
                Write-Log "Failed: $remotePath exists on the Pi with another size ($($plan.Remote[$f.Name]) bytes, local $($f.Length)); not overwritten" WARN
                $script:failed++
                continue
            }
            if ($free - $f.Length -lt $reserve) {
                Write-Log "Stopping: $rel ($($f.Length) bytes) would leave less than $minFreePercent% free on the Pi" WARN
                $full = $true
                break
            }
            if ($PSCmdlet.ShouldProcess($remotePath, "Upload ($($f.Length) bytes)")) {
                try {
                    Write-Log "Uploading $rel ($($f.Length) bytes) to $remotePath"
                    Send-File $f.FullName $remotePath
                    # Verify: the file must be listed with the same size.
                    $sent = @(Get-RemoteFiles "$remoteRoot/$($plan.Show)" | Where-Object { $_.Path -eq $f.Name -and $_.Size -eq $f.Length })
                    if ($sent.Count -eq 0) { throw 'the size on the Pi does not match after the upload' }
                } catch {
                    Write-Log "Failed: $rel : $($_.Exception.Message)" WARN
                    $script:failed++
                    $free -= $f.Length  # it may have been written; the next status of the Pi corrects this
                    if ($script:authFailed) { throw }
                    continue
                }
                [IO.File]::AppendAllText($ledgerFile, "$id`n", $utf8)
                $script:uploaded++
                $script:bytesUploaded += $f.Length
            }
            $done[$id] = $true
            $plan.Remote[$f.Name] = $f.Length
            $plan.Unwatched++
            $free -= $f.Length
        }
        if ($full) { break }
    }
} catch {
    Write-Log $_.Exception.Message ERROR
    exit 1
}

Write-Log "Done: uploaded $script:uploaded ($script:bytesUploaded bytes), already on the Pi $script:alreadyThere, excluded $script:excluded, too recent $script:skippedRecent, failed $script:failed"
exit $(if ($script:failed -gt 0) { 1 } else { 0 })

<#
.SYNOPSIS
Uploads the encoded files to the Raspberry Pi library (SFTPGo REST API).

.DESCRIPTION
Walks ENCODE_OUTPUT_DIR and uploads every *.mp4 / *.mkv (UPLOAD_EXTENSIONS) to SFTPGO_UPLOAD_DIR on SFTPGo, keeping the
directory layout. Meant to run after the encode has finished (Sleep-Computer.ps1 -UploadAfterEncode), so that the library
on the Pi (which Plex serves) gets every encoded file without anyone thinking about it.

The Pi deletes what has been watched (plex-cleanup in roles/plex), so this script must never decide from the Pi's contents whether
a file still has to go there. It keeps its own ledger instead: <data dir>\uploaded.txt holds "relative path|size" of every
file that was uploaded and verified. A file in the ledger is never uploaded again, even if it is gone from the Pi. Delete a
line to upload that file again.

A file is verified by listing the remote folder after the upload: the name must be there with the same size. A file that is
already on the Pi with the same name and size is recorded without uploading. The same name with another size is a failure
(the encoder user may not overwrite).

Files modified less than -MinAgeMinutes ago are skipped (the encoder may still be writing them); they go with the next run.

Settings come from environment variables. If .env.ps1 exists in the repository root it is loaded first.
If a value contains Japanese, save .env.ps1 as UTF-8 with BOM (Windows PowerShell 5.1 reads it as ANSI otherwise).

  SFTPGO_BASE_URL           required  e.g. http://192.168.10.55:8080
  SFTPGO_USER               required  the user needs "upload" and "create_dirs" on SFTPGO_UPLOAD_DIR (encoder)
  SFTPGO_PASSWORD           required
  ENCODE_OUTPUT_DIR         required  folder with the encoded files (the same as Add-EncodeTasks.ps1)
  SFTPGO_UPLOAD_DIR         optional  default /encoded
  UPLOAD_EXTENSIONS         optional  comma separated, default .mp4,.mkv
  UPLOAD_ENCODED_DATA_DIR   optional  where the log and the ledger go (default %ProgramData%\UploadEncoded)

Each run appends to <data dir>\logs\upload-YYYYMMDD.log (files older than 30 days are deleted).
Nothing is written or uploaded with -WhatIf.

.PARAMETER MinAgeMinutes
Skip files modified within this many minutes (default 10). Sleep-Computer.ps1 passes 0 because the encode queue is empty.

Exit code: 0 on success (including "nothing to do"), 1 on a configuration or authentication error or when any file failed.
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
$script:skippedDone = 0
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
$missing = @('SFTPGO_BASE_URL', 'SFTPGO_USER', 'SFTPGO_PASSWORD', 'ENCODE_OUTPUT_DIR') |
    Where-Object { -not [Environment]::GetEnvironmentVariable($_) }
if ($missing) {
    Write-Log "Missing environment variables: $($missing -join ', ') (see .env.ps1.example)" ERROR
    exit 1
}
$baseUrl = $env:SFTPGO_BASE_URL.TrimEnd('/')
$remoteRoot = '/' + (Get-Setting 'SFTPGO_UPLOAD_DIR' '/encoded').Trim('/')
$outputDir = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($env:ENCODE_OUTPUT_DIR)
$extensions = @((Get-Setting 'UPLOAD_EXTENSIONS' '.mp4,.mkv').Split(',') | ForEach-Object { $_.Trim().ToLowerInvariant() } | Where-Object { $_ })
if (-not (Test-Path -LiteralPath $outputDir -PathType Container)) {
    Write-Log "Not found: the encoded folder: $outputDir" ERROR
    exit 1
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

# Names and sizes in a remote folder (name -> size). A folder that does not exist yet is empty.
function Get-RemoteSizes([string]$path) {
    $uri = "$baseUrl/api/v2/user/dirs?path=$([uri]::EscapeDataString($path))"
    try {
        # Decode as UTF-8 ourselves: SFTPGo sends no charset, so Invoke-RestMethod on Windows PowerShell 5.1 reads it as ISO-8859-1.
        $res = Invoke-WebRequest -Uri $uri -Headers (Get-AuthHeader) -UseBasicParsing
    } catch {
        $status = $null
        if ($_.Exception.Response) { $status = [int]$_.Exception.Response.StatusCode }
        if ($status -eq 404) { return @{} }
        throw
    }
    $entries = [Text.Encoding]::UTF8.GetString($res.RawContentStream.ToArray()) | ConvertFrom-Json
    $sizes = @{}
    if ($null -ne $entries) {
        foreach ($e in @($entries)) { $sizes[[string]$e.name] = [int64]$e.size }
    }
    return $sizes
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

# ---- walk ----
# -LiteralPath is not available for -Filter; names may contain [ ], so list and filter by extension.
$files = @(Get-ChildItem -LiteralPath $outputDir -File -Recurse | Where-Object { $extensions -contains $_.Extension.ToLowerInvariant() } | Sort-Object FullName)
Write-Log "Found $($files.Count) file(s) ($($extensions -join ', ')) in $outputDir"

$cutoff = (Get-Date).AddMinutes(-$MinAgeMinutes)
$remoteCache = @{}
$prefix = $outputDir.TrimEnd('\') + '\'

try {
    foreach ($f in $files) {
        $rel = $f.FullName.Substring($prefix.Length).Replace('\', '/')
        $id = "$rel|$($f.Length)"
        if ($done.ContainsKey($id)) { $script:skippedDone++; continue }
        if ($f.LastWriteTime -gt $cutoff) {
            Write-Log "Skipping (modified in the last $MinAgeMinutes minutes, still being written?): $rel"
            $script:skippedRecent++
            continue
        }

        $remotePath = "$remoteRoot/$rel"
        $remoteDir = $remotePath.Substring(0, $remotePath.LastIndexOf('/'))
        if (-not $remoteCache.ContainsKey($remoteDir)) { $remoteCache[$remoteDir] = Get-RemoteSizes $remoteDir }
        $remoteSizes = $remoteCache[$remoteDir]

        if ($remoteSizes.ContainsKey($f.Name) -and $remoteSizes[$f.Name] -ne $f.Length) {
            Write-Log "Failed: $remotePath exists on the Pi with another size ($($remoteSizes[$f.Name]) bytes, local $($f.Length)); not overwritten" WARN
            $script:failed++
            continue
        }

        if (-not $remoteSizes.ContainsKey($f.Name)) {
            if (-not $PSCmdlet.ShouldProcess($remotePath, "Upload ($($f.Length) bytes)")) { continue }
            try {
                Write-Log "Uploading $rel ($($f.Length) bytes) to $remotePath"
                Send-File $f.FullName $remotePath
                # Verify: the file must be listed with the same size.
                $remoteSizes = Get-RemoteSizes $remoteDir
                $remoteCache[$remoteDir] = $remoteSizes
                if (-not $remoteSizes.ContainsKey($f.Name) -or $remoteSizes[$f.Name] -ne $f.Length) {
                    throw 'the size on the Pi does not match after the upload'
                }
            } catch {
                Write-Log "Failed: $rel : $($_.Exception.Message)" WARN
                $script:failed++
                if ($script:authFailed) { throw }
                continue
            }
            $script:uploaded++
            $script:bytesUploaded += $f.Length
        } else {
            if (-not $PSCmdlet.ShouldProcess($remotePath, 'Record (already on the Pi with the same size)')) { continue }
            Write-Log "Already on the Pi: $remotePath"
            $script:alreadyThere++
        }
        [IO.File]::AppendAllText($ledgerFile, "$id`n", $utf8)
        $done[$id] = $true
    }
} catch {
    Write-Log $_.Exception.Message ERROR
    exit 1
}

Write-Log "Done: uploaded $script:uploaded ($script:bytesUploaded bytes), already on the Pi $script:alreadyThere, in the ledger $script:skippedDone, too recent $script:skippedRecent, failed $script:failed"
exit $(if ($script:failed -gt 0) { 1 } else { 0 })

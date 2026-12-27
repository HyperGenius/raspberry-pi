<#
.SYNOPSIS
Reads UTF-8 text files (Japanese) aloud with Irodori-TTS and writes one audio file per text file.

.DESCRIPTION
A minimal script to evaluate text-to-speech on this PC. No server is needed: the model is loaded, used for all the
files and released when the process ends. The work is done by irodori_tts.py, run with the Python of Irodori-TTS.
For each file it prints a JSON line with the length, the elapsed time, their ratio (rtf) and the peak memory.

If .env.ps1 exists in the repository root it is loaded first.

  IRODORI_TTS_DIR           optional  default C:\projects\Irodori-TTS (after "uv sync --extra cu132")

.PARAMETER Path
Text files, UTF-8 (with or without BOM). Wildcards are allowed ("powershell -File" cannot pass more than one path).

.PARAMETER OutputDir
Folder for the audio files (default: the folder of the first text file). An existing file is overwritten.

.PARAMETER Readings
UTF-8 file with "term<TAB>reading" lines, replaced before synthesis (default windows\tts\readings.tsv).

.PARAMETER ReferenceWav
Recording of the voice to use. Without it, the voice is made from VoiceCaption. Use only a voice you may use.

Exit code: 0 on success, 1 on a configuration error or when the synthesis failed.

.EXAMPLE
.\scripts\ConvertTo-Speech.ps1 summary.txt -Format mp3
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true, Position = 0)][string[]]$Path,
    [string]$OutputDir,
    [ValidateSet('wav', 'mp3', 'opus')][string]$Format = 'mp3',
    [ValidateSet('cuda', 'cpu')][string]$Device = 'cuda',
    [string]$Readings,
    [string]$ReferenceWav,
    [string]$VoiceCaption = 'A calm adult woman with a clear, mid-low voice.',
    [string]$StyleCaption = 'Calm, measured news narration with crisp articulation.',
    [int]$Seed = 1
)

$ErrorActionPreference = 'Stop'

$envFile = Join-Path $PSScriptRoot '..\.env.ps1'
if (Test-Path -LiteralPath $envFile) { . $envFile }

function Stop-WithError([string]$message) {
    Write-Error $message -ErrorAction Continue
    exit 1
}
function Get-FullPath([string]$p) { $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($p) }

$irodoriDir = if ($env:IRODORI_TTS_DIR) { $env:IRODORI_TTS_DIR } else { 'C:\projects\Irodori-TTS' }
$python = Join-Path $irodoriDir '.venv\Scripts\python.exe'
if (-not (Test-Path -LiteralPath $python -PathType Leaf)) { Stop-WithError "Irodori-TTS is not installed (IRODORI_TTS_DIR): $python" }

$files = @(foreach ($p in $Path) {
    if (Test-Path -LiteralPath $p -PathType Leaf) { Get-FullPath $p }
    else {
        $found = @(Get-ChildItem -Path $p -File -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName })
        if ($found.Count -eq 0) { Stop-WithError "No text file found: $p" }
        $found
    }
})

$outDir = if ($OutputDir) { Get-FullPath $OutputDir } else { Split-Path -Parent $files[0] }
if (-not $Readings) { $Readings = Join-Path $PSScriptRoot '..\windows\tts\readings.tsv' }
$readingsFile = Get-FullPath $Readings
if (-not (Test-Path -LiteralPath $readingsFile -PathType Leaf)) { Stop-WithError "Not found: the readings file: $readingsFile" }

$pyArgs = @(
    (Join-Path $PSScriptRoot 'irodori_tts.py'), '--irodori-dir', $irodoriDir, '--output-dir', $outDir, '--format', $Format,
    '--device', $Device, '--readings', $readingsFile, '--voice-caption', $VoiceCaption, '--style-caption', $StyleCaption, '--seed', $Seed
)
if ($ReferenceWav) {
    $ref = Get-FullPath $ReferenceWav
    if (-not (Test-Path -LiteralPath $ref -PathType Leaf)) { Stop-WithError "Not found: the reference audio: $ref" }
    $pyArgs += @('--ref-wav', $ref)
}

# Libraries write progress to stderr. In Windows PowerShell 5.1, a redirected stderr with 'Stop' would end the script.
$ErrorActionPreference = 'Continue'
$env:PYTHONUTF8 = '1'
& $python @pyArgs @files
if ($LASTEXITCODE -ne 0) { Stop-WithError "irodori_tts.py failed with exit code $LASTEXITCODE" }
exit 0

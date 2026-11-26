param(
    [Parameter(Mandatory)]
    [ValidatePattern('^[a-zA-Z0-9][a-zA-Z0-9._-]{0,63}$')]
    [string]$Release,
    [string]$OutputDirectory = (Join-Path ([Environment]::GetFolderPath('UserProfile')) 'Downloads')
)
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '../print-agent')).Path
$output = (Resolve-Path -LiteralPath $OutputDirectory).Path
$filename = "achuppori-print-agent-$Release.zip"
$zipPath = Join-Path $output $filename
$hashPath = "$zipPath.sha256"
if ((Test-Path -LiteralPath $zipPath) -or (Test-Path -LiteralPath $hashPath)) {
    throw 'This release name already exists. Choose a new release tag.'
}

# Take working-copy bytes from the known application files. Runtime data stays on the Pi.
$files = @(git -C $root ls-files -- app deploy)
if ($LASTEXITCODE -ne 0 -or $files -notcontains 'app/main.py') { throw 'Cannot enumerate agent sources.' }
$untracked = @(git -C $root ls-files --others --exclude-standard -- app deploy)
if ($LASTEXITCODE -ne 0 -or $untracked.Count) { throw "Review new app/deploy files before packaging: $untracked" }
$files += '.env.example', 'requirements.txt', 'scripts/deploy.sh', 'scripts/update.sh'
Add-Type -AssemblyName System.IO.Compression
$stream = [IO.File]::Open($zipPath, 'CreateNew', 'Write', 'None')
try {
    $zip = [IO.Compression.ZipArchive]::new($stream, 'Create', $true)
    try {
        foreach ($file in $files) {
            $source = Join-Path $root $file
            $entry = $zip.CreateEntry("print-agent/$file")
            $dest = $entry.Open()
            try {
                if ($file -match '\.(sh|service|desktop)$' -or $file -eq '.env.example') {
                    $data = [Text.Encoding]::UTF8.GetBytes(([IO.File]::ReadAllText($source)).Replace("`r`n", "`n"))
                } else {
                    $data = [IO.File]::ReadAllBytes($source)
                }
                $dest.Write($data, 0, $data.Length)
            } finally { $dest.Dispose() }
        }
    } finally { $zip.Dispose() }
} catch {
    $stream.Dispose()
    Remove-Item -LiteralPath $zipPath
    throw
} finally { $stream.Dispose() }
$hash = (Get-FileHash -LiteralPath $zipPath -Algorithm SHA256).Hash.ToLowerInvariant()
[IO.File]::WriteAllText($hashPath, "$hash  $filename`n", [Text.Encoding]::ASCII)
Write-Output $zipPath $hashPath

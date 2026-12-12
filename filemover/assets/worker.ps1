param(
    [Parameter(Mandatory=$true)][string]$EnginePath,
    [Parameter(Mandatory=$true)][string]$RequestBase64
)
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false)

# Compiling takes longer than most requests, so keep the compiled engine next to
# its source. The name contains the source hash: changed source is recompiled.
function Import-Engine {
    $folder = Split-Path -Parent $EnginePath
    $sha = [Security.Cryptography.SHA256]::Create()
    $hash = [BitConverter]::ToString($sha.ComputeHash([IO.File]::ReadAllBytes($EnginePath))).Replace('-', '').Substring(0, 32)
    $library = Join-Path $folder "engine-$hash.dll"
    if (-not [IO.File]::Exists($library)) {
        $temporary = Join-Path $folder ("engine-" + [Guid]::NewGuid().ToString('N') + '.tmp.dll')
        try {
            Add-Type -Path $EnginePath -ReferencedAssemblies System.Web.Extensions -OutputAssembly $temporary -OutputType Library
            [IO.File]::Move($temporary, $library)
        } finally {
            if ([IO.File]::Exists($temporary)) { [IO.File]::Delete($temporary) }
        }
        foreach ($old in [IO.Directory]::GetFiles($folder, 'engine-*.dll')) {
            if ($old -ne $library) { try { [IO.File]::Delete($old) } catch { } }
        }
    }
    # Loading from bytes leaves the file unlocked.
    [void][Reflection.Assembly]::Load([IO.File]::ReadAllBytes($library))
    [void][FileMover.Engine]
}

try {
    try { Import-Engine } catch {
        # The cache is only an optimization. Compile in memory if it cannot be used.
        Add-Type -Path $EnginePath -ReferencedAssemblies System.Web.Extensions
    }
    [FileMover.Engine]::Run($RequestBase64)
} catch {
    @{ type = 'error'; message = $_.Exception.Message } | ConvertTo-Json -Compress
    exit 1
}

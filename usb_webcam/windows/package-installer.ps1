# Use the same packaging path for local builds and the protected signing job.
param(
    [Parameter(Mandatory)] [string]$Output,
    [string]$Inno = 'iscc',
    [string]$SigningScript
)
$ErrorActionPreference = 'Stop'
$Output = [IO.Path]::GetFullPath($Output)
$payload = Join-Path $Output 'dist/VDO.Ninja Webcam'
$innoOptions = @()
if ($SigningScript) {
    $signer = (Get-Item -LiteralPath $SigningScript).FullName
    if ([IO.Path]::GetExtension($signer) -ne '.ps1') { throw 'SigningScript must be a PowerShell script.' }
    foreach ($name in @('VDO.Ninja Webcam.exe','vdo-ninja-camera.dll','vdo-ninja-frames.exe')) {
        $path = Join-Path $payload $name
        & powershell.exe -NoProfile -NonInteractive -File $signer $path
        if ($LASTEXITCODE) { throw "Signing failed for $name" }
        $signature = Get-AuthenticodeSignature -LiteralPath $path
        if (-not $signature.SignerCertificate -or -not $signature.TimeStamperCertificate) {
            throw "Missing time-stamped signature on $name"
        }
    }
    # Inno signs the installer and uninstaller with the same external signer.
    # Keep 32-bit ISCC from launching an x86 signing client on hosted Windows.
    $shell = if ($env:GITHUB_ACTIONS -eq 'true') { 'pwsh.exe' } else { 'powershell.exe' }
    $innoOptions = @('/DSignRelease', ('/Swebcam={1} -NoProfile -NonInteractive -File $q{0}$q $f' -f $signer.Replace('$','$$'), $shell))
}
# Camera clients and an existing ADB server can keep DLLs loaded across an
# upgrade. Give each distinct payload its own directory and reuse identical files.
$manifest = foreach ($file in Get-ChildItem -LiteralPath $payload -File -Recurse | Sort-Object FullName) {
    $file.FullName.Substring($payload.Length) + ' ' + (Get-FileHash -LiteralPath $file.FullName).Hash
}
$sha = [Security.Cryptography.SHA256]::Create()
try {
    $digest = $sha.ComputeHash([Text.Encoding]::UTF8.GetBytes(($manifest -join "`n")))
    $payloadId = [BitConverter]::ToString($digest).Replace('-', '').Substring(0, 20)
} finally { $sha.Dispose() }
& $Inno @innoOptions "/DPayload=$payload" "/DPayloadId=$payloadId" "/DOutputPath=$Output" (Join-Path $PSScriptRoot 'setup.iss')
if ($LASTEXITCODE) { throw 'Installer build failed' }

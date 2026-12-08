#requires -Version 5.1
param([Parameter(Mandatory)][string]$OutputDirectory)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$destination = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputDirectory).TrimEnd('\', '/')
if ([string]::IsNullOrWhiteSpace($destination) -or $destination.EndsWith(':')) {
    throw 'Choose a valid new output directory path.'
}
if (Test-Path -LiteralPath $destination) { throw 'Choose a new output directory; existing files are preserved.' }
$clientPublicPath = Join-Path $PSScriptRoot 'client-public.bin'
if (!(Test-Path -LiteralPath $clientPublicPath -PathType Leaf)) {
    $clientPublicPath = Join-Path $PSScriptRoot '../src/protocol/fixtures/crypto/client-public.bin'
}
$clientPublic = [IO.File]::ReadAllBytes($clientPublicPath)
$digest = [Security.Cryptography.SHA256]::Create()
try { $hash = [BitConverter]::ToString($digest.ComputeHash($clientPublic)).Replace('-', '') }
finally { $digest.Dispose() }
if ($clientPublic.Length -ne 256 -or $hash -ne '5BA34BA37F6FAE972D6DB471DD6970BEC00227DFDCA6D27E00799EC027AEEFF5') {
    throw 'The bundled CNBetaWin3.5.1 client public key does not match.'
}

$parent = [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($destination)).FullName
$stage = Join-Path $parent ('.pyrois-keys-' + [guid]::NewGuid().ToString('N'))
$serverDir = Join-Path $stage 'private'
$patchDir = Join-Path $stage 'eous'
$keysFile = Join-Path $serverDir 'keys.bin'
$xmlFiles = @((Join-Path $patchDir 'sdk_public_key.xml'), (Join-Path $patchDir 'server_public_key.xml'))
# Windows PowerShell 5.1 exposes RSA.Create().KeySize as read-only.
$rsa = [Security.Cryptography.RSACryptoServiceProvider]::new(1024)
$parameters = $null
$blob = [byte[]]::new(512)
try {
    $rsa.PersistKeyInCsp = $false
    $parameters = $rsa.ExportParameters($true)
    if ($parameters.Modulus.Length -ne 128 -or $parameters.D.Length -ne 128 -or
        [Convert]::ToBase64String($parameters.Exponent) -cne 'AQAB') { throw 'Unsupported RSA parameters.' }
    $clientPublic.CopyTo($blob, 0)
    $parameters.Modulus.CopyTo($blob, 256)
    $parameters.D.CopyTo($blob, 384)
    $modulus = [Convert]::ToBase64String($parameters.Modulus)
    $xml = "<RSAKeyValue><Modulus>$modulus</Modulus><Exponent>AQAB</Exponent></RSAKeyValue>"
    [void][IO.Directory]::CreateDirectory($serverDir)
    [void][IO.Directory]::CreateDirectory($patchDir)
    [IO.File]::WriteAllBytes($keysFile, $blob)
    foreach ($file in $xmlFiles) { [IO.File]::WriteAllText($file, $xml, [Text.Encoding]::ASCII) }
    [IO.Directory]::Move($stage, $destination)
} finally {
    [Array]::Clear($blob, 0, $blob.Length)
    if ($null -ne $parameters) {
        foreach ($field in 'D', 'P', 'Q', 'DP', 'DQ', 'InverseQ') {
            $part = $parameters.$field
            if ($null -ne $part) { [Array]::Clear($part, 0, $part.Length) }
        }
    }
    $rsa.Dispose()
    if ([IO.Directory]::Exists($stage)) {
        foreach ($file in @($keysFile) + $xmlFiles) {
            try { if ([IO.File]::Exists($file)) { [IO.File]::Delete($file) } } catch {}
        }
        foreach ($dir in $patchDir, $serverDir, $stage) {
            try { if ([IO.Directory]::Exists($dir)) { [IO.Directory]::Delete($dir, $false) } } catch {}
        }
    }
}
Write-Output 'Created private/keys.bin and both matching public XML files in the selected directory.'

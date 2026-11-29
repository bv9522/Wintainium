function Get-WintainiumPortableExecutableArchitecture {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path)

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return 'unknown' }
    $stream = $null
    try {
        $stream = [System.IO.File]::OpenRead($Path)
        return Get-WintainiumPortableExecutableArchitectureFromStream -Stream $stream
    }
    catch { return 'unknown' }
    finally { if ($null -ne $stream) { $stream.Dispose() } }
}

function Resolve-WintainiumInstallerPayloadArchitecture {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][psobject]$DownloadResult,
        [Parameter(Mandatory)][psobject]$SelectedArtifact,
        [Parameter(Mandatory)][psobject]$VerificationResult,
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$MachineArchitecture
    )

    $path = if ($null -ne $DownloadResult -and $DownloadResult.PSObject.Properties['DestinationPath']) { [string]$DownloadResult.DestinationPath } else { '' }
    $verificationSuccessful = if ($VerificationResult.PSObject.Properties['IsSuccessful']) { [bool]$VerificationResult.IsSuccessful } else { $true }
    $validVerification = $null -ne $DownloadResult -and [string]$DownloadResult.Status -eq 'Downloaded' -and $verificationSuccessful -and
        ([string]$VerificationResult.Status -in @('Verified','VerifiedWithReducedAssurance','VerifiedWithAuthenticode')) -and ([string]$VerificationResult.Algorithm -in @('SHA256','MD5','Authenticode'))
    if (-not $validVerification) {
        return [pscustomobject][ordered]@{
            IsSuccessful=$false; Status='Unresolved'; ReasonCode='VerifiedArtifactRequired'
            Reason='Static architecture inspection requires a completed artifact with supported checksum verification.'
            PayloadArchitectures=@(); ResolvedArchitecture=$null; Inspector='native-static'; StaticInspection=$null
        }
    }
    if ([string]::IsNullOrWhiteSpace($path) -or -not (Test-Path -LiteralPath $path -PathType Leaf)) {
        return [pscustomobject][ordered]@{
            IsSuccessful=$false; Status='Unresolved'; ReasonCode='ArtifactPathMissing'
            Reason='The verified installer file is unavailable.'
            PayloadArchitectures=@(); ResolvedArchitecture=$null; Inspector='native-static'; StaticInspection=$null
        }
    }

    $format = if ($SelectedArtifact.PSObject.Properties['Format']) { [string]$SelectedArtifact.Format } else { [System.IO.Path]::GetExtension($path).TrimStart('.') }
    $inspection = Inspect-WintainiumArtifactStaticArchitecture -Path $path -Format $format
    $verifiedAlgorithm = if ($VerificationResult.PSObject.Properties['Algorithm']) { [string]$VerificationResult.Algorithm } else { '' }
    $verifiedHash = if ($verifiedAlgorithm -ieq 'Authenticode' -and $VerificationResult.PSObject.Properties['FileSHA256']) {
        [string]$VerificationResult.FileSHA256
    } elseif ($VerificationResult.PSObject.Properties['ActualHash']) {
        [string]$VerificationResult.ActualHash
    } else { '' }
    $inspectionHashMatches = $true
    if (-not [string]::IsNullOrWhiteSpace($verifiedHash)) {
        if ($verifiedAlgorithm -ieq 'SHA256' -or $verifiedAlgorithm -ieq 'Authenticode') {
            $inspectionHashMatches = [string]$inspection.SHA256 -ieq $verifiedHash
        }
        elseif ($verifiedAlgorithm -ieq 'MD5') {
            try { $inspectionHashMatches = (Get-FileHash -LiteralPath $path -Algorithm MD5 -ErrorAction Stop).Hash -ieq $verifiedHash }
            catch { $inspectionHashMatches = $false }
        }
    }
    if (-not $inspectionHashMatches) {
        $inspection.IsSuccessful=$false
        $inspection.Status='Unresolved'
        $inspection.ReasonCode='ArtifactChangedAfterVerification'
        $inspection.ResolvedArchitecture=$null
        $inspection.PayloadArchitectures=@()
        $inspection.Reason='The artifact hash changed between verification and static inspection; architecture evidence is discarded.'
    }
    $outerArchitecture = [string]$inspection.OuterArchitecture
    $payloadArchitectures = @($inspection.PayloadArchitectures)
    $resolvedArchitecture = $inspection.ResolvedArchitecture

    if ($inspection.Status -eq 'Resolved' -and $resolvedArchitecture -in @('x86','x64','arm64')) {
        return [pscustomobject][ordered]@{
            IsSuccessful=$true
            Status='Resolved'
            ReasonCode=[string]$inspection.ReasonCode
            Reason=[string]$inspection.Reason
            PayloadArchitectures=$payloadArchitectures
            ResolvedArchitecture=[string]$resolvedArchitecture
            OuterArchitecture=$outerArchitecture
            Inspector=[string]$inspection.Inspector
            SHA256=[string]$inspection.SHA256
            Authenticode=$inspection.Authenticode
            StaticInspection=$inspection
        }
    }

    $reason = [string]$inspection.Reason
    if ($format -ieq 'exe' -or [System.IO.Path]::GetExtension($path) -ieq '.exe') {
        $reason = 'The PE header establishes the outer executable architecture only. Static inspection has not established the installed payload architecture.'
    }
    [pscustomobject][ordered]@{
        IsSuccessful=$false
        Status='Unresolved'
        ReasonCode=[string]$inspection.ReasonCode
        Reason=$reason
        PayloadArchitectures=$payloadArchitectures
        ResolvedArchitecture=$null
        OuterArchitecture=$outerArchitecture
        Inspector=[string]$inspection.Inspector
        SHA256=[string]$inspection.SHA256
        Authenticode=$inspection.Authenticode
        StaticInspection=$inspection
    }
}

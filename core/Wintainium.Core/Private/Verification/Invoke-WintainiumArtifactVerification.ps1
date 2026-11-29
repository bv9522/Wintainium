function Invoke-WintainiumArtifactVerification {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [psobject]$DownloadResult,
        [Parameter(Mandatory)] [psobject]$SelectedArtifact,
        [string]$OperationId,
        [switch]$AllowLegacyMd5Verification,
        [string[]]$TrustedAuthenticodeSignerThumbprints = @()
    )

    $resolvedOperationId = if ($PSBoundParameters.ContainsKey('OperationId')) { $OperationId } elseif ($null -ne $DownloadResult -and $DownloadResult.PSObject.Properties['OperationId']) { [string]$DownloadResult.OperationId } else { $null }
    $destinationPath = if ($null -ne $DownloadResult -and $DownloadResult.PSObject.Properties['DestinationPath']) { [string]$DownloadResult.DestinationPath } else { $null }
    $artifactFileName = if ($null -ne $SelectedArtifact -and $SelectedArtifact.PSObject.Properties['FileName']) { [string]$SelectedArtifact.FileName } else { $null }
    $downloadedFileName = if (-not [string]::IsNullOrWhiteSpace($destinationPath)) { [IO.Path]::GetFileName($destinationPath) } else { $null }
    $downloadedFileLength = $null
    $failed = {
        param([string]$Kind,[string]$Message)
        [pscustomobject][ordered]@{ OperationId=$resolvedOperationId; Status='Failed'; IsSuccessful=$false; FailureKind=$Kind; Algorithm=$null; ExpectedHash=$null; ActualHash=$null; VerificationLevel=$null; UserAuthorized=$false; ArtifactFileName=$artifactFileName; DownloadedFileName=$downloadedFileName; DownloadedFileLength=$downloadedFileLength; DestinationPath=$destinationPath; ErrorMessage=$Message }
    }

    if ($null -eq $DownloadResult -or $null -eq $SelectedArtifact) { return & $failed 'InputInvalid' 'DownloadResult and SelectedArtifact are required.' }
    if (-not $DownloadResult.PSObject.Properties['Status']) { return & $failed 'InputInvalid' 'DownloadResult is missing Status.' }
    if ([string]$DownloadResult.Status -ne 'Downloaded') { return & $failed 'DownloadNotCompleted' 'Artifact verification requires a completed download.' }
    if ([string]::IsNullOrWhiteSpace($destinationPath)) { return & $failed 'DestinationMissing' 'The download result does not contain a destination path.' }
    if (-not (Test-Path -LiteralPath $destinationPath -PathType Leaf)) { return & $failed 'DestinationMissing' 'The downloaded artifact does not exist as a regular file.' }
    try { $downloadedFileLength = [long](Get-Item -LiteralPath $destinationPath -ErrorAction Stop).Length }
    catch { return & $failed 'VerificationFailed' 'The downloaded artifact file metadata could not be read.' }
    $hashes = if ($SelectedArtifact.PSObject.Properties['Hashes']) { $SelectedArtifact.Hashes } else { $null }
    $claims = [System.Collections.Generic.List[object]]::new()
    if ($hashes -is [System.Collections.IDictionary]) {
        foreach ($key in $hashes.Keys) { $claims.Add([pscustomobject]@{ Algorithm=[string]$key; Value=[string]$hashes[$key] }) }
    } else {
        foreach ($claim in @($hashes)) {
            if ($null -ne $claim -and $claim.PSObject.Properties['Algorithm'] -and $claim.PSObject.Properties['Value']) {
                $claims.Add([pscustomobject]@{ Algorithm=[string]$claim.Algorithm; Value=[string]$claim.Value })
            } else {
                return & $failed 'VerificationMetadataInvalid' 'A hash claim is missing Algorithm or Value.'
            }
        }
    }

    $sha256Claims = @($claims | Where-Object { $_.Algorithm -ieq 'SHA256' })
    $trustedThumbprints = @($TrustedAuthenticodeSignerThumbprints | ForEach-Object { ([string]$_).Replace(' ','').ToUpperInvariant() } | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Select-Object -Unique)

    if ($sha256Claims.Count -eq 0 -and $trustedThumbprints.Count -gt 0) {
        if (@($trustedThumbprints | Where-Object { $_ -notmatch '^[0-9A-F]{40}    if ($claims.Count -gt 0 -and $sha256Claims.Count -eq 0) {
        $publisherMd5Claims = [System.Collections.Generic.List[object]]::new()
        if ($hashes -isnot [System.Collections.IDictionary]) {
            foreach ($claim in @($hashes)) {
                if ($null -ne $claim -and
                    $claim.PSObject.Properties['Algorithm'] -and [string]$claim.Algorithm -ieq 'MD5' -and
                    $claim.PSObject.Properties['Value'] -and
                    $claim.PSObject.Properties['Source'] -and [string]$claim.Source -ceq 'OfficialDownloadPageChecksum') {
                    $publisherMd5Claims.Add([pscustomobject]@{ Algorithm='MD5'; Value=[string]$claim.Value })
                }
            }
        }

        if ($AllowLegacyMd5Verification -and $publisherMd5Claims.Count -gt 0) {
            foreach ($claim in $publisherMd5Claims) {
                if ([string]::IsNullOrWhiteSpace($claim.Value) -or $claim.Value -notmatch '^[0-9A-Fa-f]{32}$') {
                    return & $failed 'VerificationMetadataInvalid' 'A publisher-declared MD5 verification value is not a valid 32-character hexadecimal digest.'
                }
            }
            try { $actualMd5 = (Get-FileHash -LiteralPath $destinationPath -Algorithm MD5 -ErrorAction Stop).Hash.ToUpperInvariant() }
            catch { return & $failed 'VerificationFailed' 'The downloaded artifact could not be hashed for legacy MD5 verification.' }
            foreach ($claim in $publisherMd5Claims) {
                if ($actualMd5 -cne $claim.Value.ToUpperInvariant()) {
                    return [pscustomobject][ordered]@{ OperationId=$resolvedOperationId; Status='Failed'; IsSuccessful=$false; FailureKind='HashMismatch'; Algorithm='MD5'; ExpectedHash=$claim.Value.ToUpperInvariant(); ActualHash=$actualMd5; VerificationLevel='ReducedAssurance'; UserAuthorized=$true; ArtifactFileName=$artifactFileName; DownloadedFileName=$downloadedFileName; DownloadedFileLength=$downloadedFileLength; DestinationPath=$destinationPath; ErrorMessage='The downloaded artifact MD5 does not match the publisher-declared checksum.' }
                }
            }
            return [pscustomobject][ordered]@{ OperationId=$resolvedOperationId; Status='VerifiedWithReducedAssurance'; IsSuccessful=$true; FailureKind=$null; ReasonCode='LegacyMd5UserAuthorized'; Reason='Publisher-declared MD5 matched after explicit user authorization; verification assurance is reduced.'; Algorithm='MD5'; ExpectedHash=$publisherMd5Claims[0].Value.ToUpperInvariant(); ActualHash=$actualMd5; VerificationLevel='ReducedAssurance'; UserAuthorized=$true; ArtifactFileName=$artifactFileName; DownloadedFileName=$downloadedFileName; DownloadedFileLength=$downloadedFileLength; DestinationPath=$destinationPath; ErrorMessage=$null }
        }
        if ($publisherMd5Claims.Count -gt 0) { return & $failed 'UnsupportedVerificationAlgorithm' 'A publisher-declared MD5 checksum from the official download page is available; explicit per-operation user authorization is required to use reduced-assurance verification.' }
        return & $failed 'UnsupportedVerificationAlgorithm' 'The artifact declares no supported SHA256 verification evidence.'
    }
    if ($sha256Claims.Count -eq 0) { return & $failed 'VerificationMetadataMissing' 'The selected artifact contains no SHA256 verification evidence.' }

    foreach ($claim in $sha256Claims) {
        if ([string]::IsNullOrWhiteSpace($claim.Value) -or $claim.Value -notmatch '^[0-9A-Fa-f]{64}$') { return & $failed 'VerificationMetadataInvalid' 'A SHA256 verification value is not a valid 64-character hexadecimal digest.' }
    }

    try { $actualHash = (Get-FileHash -LiteralPath $destinationPath -Algorithm SHA256 -ErrorAction Stop).Hash.ToUpperInvariant() }
    catch { return & $failed 'VerificationFailed' 'The downloaded artifact could not be hashed for verification.' }

    foreach ($claim in $sha256Claims) {
        if ($actualHash -cne $claim.Value.ToUpperInvariant()) {
            return [pscustomobject][ordered]@{ OperationId=$resolvedOperationId; Status='Failed'; IsSuccessful=$false; FailureKind='HashMismatch'; Algorithm='SHA256'; ExpectedHash=$claim.Value.ToUpperInvariant(); ActualHash=$actualHash; VerificationLevel='Strong'; UserAuthorized=$false; ArtifactFileName=$artifactFileName; DownloadedFileName=$downloadedFileName; DownloadedFileLength=$downloadedFileLength; DestinationPath=$destinationPath; ErrorMessage='The downloaded artifact hash does not match the declared SHA256 verification evidence.' }
        }
    }

    [pscustomobject][ordered]@{ OperationId=$resolvedOperationId; Status='Verified'; IsSuccessful=$true; FailureKind=$null; Algorithm='SHA256'; ExpectedHash=$sha256Claims[0].Value.ToUpperInvariant(); ActualHash=$actualHash; VerificationLevel='Strong'; UserAuthorized=$false; ArtifactFileName=$artifactFileName; DownloadedFileName=$downloadedFileName; DownloadedFileLength=$downloadedFileLength; DestinationPath=$destinationPath; ErrorMessage=$null }
}
 }).Count -gt 0) {
            return & $failed 'AuthenticodeTrustPolicyInvalid' 'A trusted Authenticode signer thumbprint is not a valid 40-character certificate thumbprint.'
        }
        if (-not (Get-Command Get-AuthenticodeSignature -ErrorAction SilentlyContinue)) {
            return & $failed 'AuthenticodeUnavailable' 'Authenticode signature verification is unavailable on this system.'
        }

        try { $signature = Get-AuthenticodeSignature -LiteralPath $destinationPath -ErrorAction Stop }
        catch { return & $failed 'AuthenticodeInspectionFailed' 'The downloaded artifact Authenticode signature could not be inspected.' }

        if ($null -eq $signature -or [string]$signature.Status -cne 'Valid') {
            $signatureStatus = if ($null -ne $signature) { [string]$signature.Status } else { 'Unavailable' }
            $signatureMessage = if ($null -ne $signature) { [string]$signature.StatusMessage } else { 'No signature result was returned.' }
            return & $failed 'AuthenticodeSignatureInvalid' ("The downloaded artifact Authenticode signature is not valid (status: {0}). {1}" -f $signatureStatus,$signatureMessage)
        }

        $signerCertificate = $signature.SignerCertificate
        if ($null -eq $signerCertificate -or [string]::IsNullOrWhiteSpace([string]$signerCertificate.Thumbprint)) {
            return & $failed 'AuthenticodeSignerMissing' 'The valid Authenticode signature did not expose a signer certificate.'
        }

        $actualSignerThumbprint = ([string]$signerCertificate.Thumbprint).Replace(' ','').ToUpperInvariant()
        if ($trustedThumbprints -cnotcontains $actualSignerThumbprint) {
            return & $failed 'AuthenticodeSignerNotTrusted' 'The Authenticode signature is valid, but its signer certificate thumbprint is not in the manifest trusted-publisher allowlist.'
        }

        $codeSigningEkuPresent = $false
        try {
            foreach ($extension in @($signerCertificate.Extensions)) {
                if ($null -eq $extension -or [string]$extension.Oid.Value -cne '2.5.29.37') { continue }
                $ekuExtension = [System.Security.Cryptography.X509Certificates.X509EnhancedKeyUsageExtension]$extension
                foreach ($oid in $ekuExtension.EnhancedKeyUsages) {
                    if ([string]$oid.Value -ceq '1.3.6.1.5.5.7.3.3') { $codeSigningEkuPresent = $true; break }
                }
            }
        } catch { $codeSigningEkuPresent = $false }
        if (-not $codeSigningEkuPresent) {
            return & $failed 'AuthenticodeCodeSigningEkuMissing' 'The trusted signer certificate does not declare the Code Signing extended key usage.'
        }

        try { $fileSha256 = (Get-FileHash -LiteralPath $destinationPath -Algorithm SHA256 -ErrorAction Stop).Hash.ToUpperInvariant() }
        catch { return & $failed 'VerificationFailed' 'The downloaded artifact could not be SHA256-hashed after Authenticode verification.' }

        return [pscustomobject][ordered]@{
            OperationId=$resolvedOperationId
            Status='VerifiedWithAuthenticode'
            IsSuccessful=$true
            FailureKind=$null
            Algorithm='Authenticode'
            ExpectedHash=$null
            ActualHash=$null
            FileSHA256=$fileSha256
            VerificationLevel='Strong'
            UserAuthorized=$false
            SignerSubject=[string]$signerCertificate.Subject
            SignerIssuer=[string]$signerCertificate.Issuer
            SignerThumbprint=$actualSignerThumbprint
            TrustedSignerThumbprints=$trustedThumbprints
            ArtifactFileName=$artifactFileName
            DownloadedFileName=$downloadedFileName
            DownloadedFileLength=$downloadedFileLength
            DestinationPath=$destinationPath
            ErrorMessage=$null
        }
    }

    if ($claims.Count -eq 0) {
        return & $failed 'VerificationMetadataMissing' 'The selected artifact contains no SHA256 verification evidence or explicitly trusted Authenticode signer policy.'
    }
    if ($claims.Count -gt 0 -and $sha256Claims.Count -eq 0) {
        $publisherMd5Claims = [System.Collections.Generic.List[object]]::new()
        if ($hashes -isnot [System.Collections.IDictionary]) {
            foreach ($claim in @($hashes)) {
                if ($null -ne $claim -and
                    $claim.PSObject.Properties['Algorithm'] -and [string]$claim.Algorithm -ieq 'MD5' -and
                    $claim.PSObject.Properties['Value'] -and
                    $claim.PSObject.Properties['Source'] -and [string]$claim.Source -ceq 'OfficialDownloadPageChecksum') {
                    $publisherMd5Claims.Add([pscustomobject]@{ Algorithm='MD5'; Value=[string]$claim.Value })
                }
            }
        }

        if ($AllowLegacyMd5Verification -and $publisherMd5Claims.Count -gt 0) {
            foreach ($claim in $publisherMd5Claims) {
                if ([string]::IsNullOrWhiteSpace($claim.Value) -or $claim.Value -notmatch '^[0-9A-Fa-f]{32}$') {
                    return & $failed 'VerificationMetadataInvalid' 'A publisher-declared MD5 verification value is not a valid 32-character hexadecimal digest.'
                }
            }
            try { $actualMd5 = (Get-FileHash -LiteralPath $destinationPath -Algorithm MD5 -ErrorAction Stop).Hash.ToUpperInvariant() }
            catch { return & $failed 'VerificationFailed' 'The downloaded artifact could not be hashed for legacy MD5 verification.' }
            foreach ($claim in $publisherMd5Claims) {
                if ($actualMd5 -cne $claim.Value.ToUpperInvariant()) {
                    return [pscustomobject][ordered]@{ OperationId=$resolvedOperationId; Status='Failed'; IsSuccessful=$false; FailureKind='HashMismatch'; Algorithm='MD5'; ExpectedHash=$claim.Value.ToUpperInvariant(); ActualHash=$actualMd5; VerificationLevel='ReducedAssurance'; UserAuthorized=$true; ArtifactFileName=$artifactFileName; DownloadedFileName=$downloadedFileName; DownloadedFileLength=$downloadedFileLength; DestinationPath=$destinationPath; ErrorMessage='The downloaded artifact MD5 does not match the publisher-declared checksum.' }
                }
            }
            return [pscustomobject][ordered]@{ OperationId=$resolvedOperationId; Status='VerifiedWithReducedAssurance'; IsSuccessful=$true; FailureKind=$null; ReasonCode='LegacyMd5UserAuthorized'; Reason='Publisher-declared MD5 matched after explicit user authorization; verification assurance is reduced.'; Algorithm='MD5'; ExpectedHash=$publisherMd5Claims[0].Value.ToUpperInvariant(); ActualHash=$actualMd5; VerificationLevel='ReducedAssurance'; UserAuthorized=$true; ArtifactFileName=$artifactFileName; DownloadedFileName=$downloadedFileName; DownloadedFileLength=$downloadedFileLength; DestinationPath=$destinationPath; ErrorMessage=$null }
        }
        if ($publisherMd5Claims.Count -gt 0) { return & $failed 'UnsupportedVerificationAlgorithm' 'A publisher-declared MD5 checksum from the official download page is available; explicit per-operation user authorization is required to use reduced-assurance verification.' }
        return & $failed 'UnsupportedVerificationAlgorithm' 'The artifact declares no supported SHA256 verification evidence.'
    }
    if ($sha256Claims.Count -eq 0) { return & $failed 'VerificationMetadataMissing' 'The selected artifact contains no SHA256 verification evidence.' }

    foreach ($claim in $sha256Claims) {
        if ([string]::IsNullOrWhiteSpace($claim.Value) -or $claim.Value -notmatch '^[0-9A-Fa-f]{64}$') { return & $failed 'VerificationMetadataInvalid' 'A SHA256 verification value is not a valid 64-character hexadecimal digest.' }
    }

    try { $actualHash = (Get-FileHash -LiteralPath $destinationPath -Algorithm SHA256 -ErrorAction Stop).Hash.ToUpperInvariant() }
    catch { return & $failed 'VerificationFailed' 'The downloaded artifact could not be hashed for verification.' }

    foreach ($claim in $sha256Claims) {
        if ($actualHash -cne $claim.Value.ToUpperInvariant()) {
            return [pscustomobject][ordered]@{ OperationId=$resolvedOperationId; Status='Failed'; IsSuccessful=$false; FailureKind='HashMismatch'; Algorithm='SHA256'; ExpectedHash=$claim.Value.ToUpperInvariant(); ActualHash=$actualHash; VerificationLevel='Strong'; UserAuthorized=$false; ArtifactFileName=$artifactFileName; DownloadedFileName=$downloadedFileName; DownloadedFileLength=$downloadedFileLength; DestinationPath=$destinationPath; ErrorMessage='The downloaded artifact hash does not match the declared SHA256 verification evidence.' }
        }
    }

    [pscustomobject][ordered]@{ OperationId=$resolvedOperationId; Status='Verified'; IsSuccessful=$true; FailureKind=$null; Algorithm='SHA256'; ExpectedHash=$sha256Claims[0].Value.ToUpperInvariant(); ActualHash=$actualHash; VerificationLevel='Strong'; UserAuthorized=$false; ArtifactFileName=$artifactFileName; DownloadedFileName=$downloadedFileName; DownloadedFileLength=$downloadedFileLength; DestinationPath=$destinationPath; ErrorMessage=$null }
}

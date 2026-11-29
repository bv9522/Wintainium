function Test-WintainiumAcquisitionHostWithinTrustDomain {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$HostName,[Parameter(Mandatory)][string]$TrustDomain)
    $hostValue=$HostName.TrimEnd('.').ToLowerInvariant()
    $domainValue=$TrustDomain.TrimEnd('.').ToLowerInvariant()
    return $hostValue -eq $domainValue -or $hostValue.EndsWith('.'+$domainValue,[System.StringComparison]::Ordinal)
}

function Resolve-WintainiumArtifactAcquisitionPolicy {
    [CmdletBinding()]
    param([AllowNull()][psobject]$Manifest,[Parameter(Mandatory)][psobject]$SelectedArtifact,[Parameter(Mandatory)][string]$FinalUri)

    $hasPublisherSha256=$false
    if($SelectedArtifact.PSObject.Properties['Hashes'] -and $null -ne $SelectedArtifact.Hashes){
        $hashes=$SelectedArtifact.Hashes
        if($hashes -is [System.Collections.IDictionary]){
            foreach($name in $hashes.Keys){
                if([string]$name -ieq 'SHA256' -and [string]$hashes[$name] -match '^[0-9A-Fa-f]{64}
    $artifactUri=$null;$finalUriObject=$null
    if(-not [Uri]::TryCreate([string]$SelectedArtifact.Uri,[UriKind]::Absolute,[ref]$artifactUri) -or $artifactUri.Scheme -ine 'https' -or $artifactUri.UserInfo -or $artifactUri.Fragment){
        return [pscustomobject][ordered]@{Allowed=$false;Mode='InvalidSource';Decision='Rejected';AssuranceLevel='None';ReasonCode='ArtifactUriInvalid';Reason='Artifact source must be absolute HTTPS without credentials or fragments.';PublisherSha256Present=$hasPublisherSha256;SourceHost=$null;ArtifactHost=$null;FinalHost=$null;AllowedHosts=@()}
    }
    if(-not [Uri]::TryCreate($FinalUri,[UriKind]::Absolute,[ref]$finalUriObject) -or $finalUriObject.Scheme -ine 'https' -or $finalUriObject.UserInfo -or $finalUriObject.Fragment){
        return [pscustomobject][ordered]@{Allowed=$false;Mode='InvalidDestination';Decision='Rejected';AssuranceLevel='None';ReasonCode='FinalUriInvalid';Reason='Final destination must remain HTTPS without credentials or fragments.';PublisherSha256Present=$hasPublisherSha256;SourceHost=$null;ArtifactHost=$artifactUri.Host;FinalHost=$null;AllowedHosts=@()}
    }
    if($null -eq $Manifest){
        return [pscustomobject][ordered]@{Allowed=$true;Mode='PolicyNotSupplied';Decision='AcquisitionOnly';AssuranceLevel='Unclassified';ReasonCode='ManifestPolicyNotSupplied';Reason='No manifest policy was supplied; acquisition does not assert source trust.';PublisherSha256Present=$hasPublisherSha256;SourceHost=$null;ArtifactHost=$artifactUri.Host;FinalHost=$finalUriObject.Host;AllowedHosts=@()}
    }
    $manifestPolicy=$null
    if($Manifest.PSObject.Properties['Artifact'] -and $Manifest.Artifact.PSObject.Properties['acquisitionPolicy']){$manifestPolicy=$Manifest.Artifact.acquisitionPolicy}
    $mode=if($null -ne $manifestPolicy -and $manifestPolicy.PSObject.Properties['mode']){[string]$manifestPolicy.mode}else{'publisherEvidenceRequired'}
    if($mode -notin @('publisherEvidenceRequired','officialHttpsSourceAllowed')){
        return [pscustomobject][ordered]@{Allowed=$false;Mode=$mode;Decision='Rejected';AssuranceLevel='None';ReasonCode='AcquisitionPolicyInvalid';Reason='Unsupported acquisition policy mode.';PublisherSha256Present=$hasPublisherSha256;SourceHost=$null;ArtifactHost=$artifactUri.Host;FinalHost=$finalUriObject.Host;AllowedHosts=@()}
    }
    $sourcePage=$null
    if($SelectedArtifact.PSObject.Properties['SourcePageUri']){[void][Uri]::TryCreate([string]$SelectedArtifact.SourcePageUri,[UriKind]::Absolute,[ref]$sourcePage)}
    $canonical=$null
    if($Manifest.PSObject.Properties['Source'] -and $Manifest.Source.PSObject.Properties['canonicalUri']){[void][Uri]::TryCreate([string]$Manifest.Source.canonicalUri,[UriKind]::Absolute,[ref]$canonical)}
    $sourceHost=if($canonical -and $canonical.Scheme -ieq 'https'){$canonical.Host}elseif($sourcePage -and $sourcePage.Scheme -ieq 'https'){$sourcePage.Host}else{$null}
    $extraHosts=@()
    if($manifestPolicy -and $manifestPolicy.PSObject.Properties['trustedRedirectHosts']){$extraHosts=@($manifestPolicy.trustedRedirectHosts|ForEach-Object{([string]$_).Trim().TrimEnd('.').ToLowerInvariant()}|Where-Object{$_})}
    $allowedHosts=@($artifactUri.Host.ToLowerInvariant())
    if($sourcePage -and $sourcePage.Scheme -ieq 'https'){$allowedHosts+=$sourcePage.Host.ToLowerInvariant()}
    if($canonical -and $canonical.Scheme -ieq 'https'){$allowedHosts+=$canonical.Host.ToLowerInvariant()}
    $allowedHosts+=$extraHosts;$allowedHosts=@($allowedHosts|Sort-Object -Unique)
    $finalHostAllowed=($allowedHosts -contains $finalUriObject.Host.ToLowerInvariant()) -or ($sourceHost -and (Test-WintainiumAcquisitionHostWithinTrustDomain -HostName $finalUriObject.Host -TrustDomain $sourceHost))
    if($mode -eq 'publisherEvidenceRequired'){
        $allowed=$hasPublisherSha256 -and $finalHostAllowed
        $reasonCode=if(-not $hasPublisherSha256){'PublisherEvidenceRequired'}elseif(-not $finalHostAllowed){'RedirectHostNotTrusted'}else{'PublisherEvidencePresent'}
        $reason=if(-not $hasPublisherSha256){'Publisher SHA-256 is required; source-only acquisition is not authorized.'}elseif(-not $finalHostAllowed){'Final host is outside the declared source/artifact trust policy.'}else{'Publisher SHA-256 is present; verification remains mandatory.'}
        return [pscustomobject][ordered]@{Allowed=$allowed;Mode=$mode;Decision=if($allowed){'PublisherEvidenceAcquisition'}else{'Rejected'};AssuranceLevel=if($allowed){'PublisherEvidencePendingVerification'}else{'None'};ReasonCode=$reasonCode;Reason=$reason;PublisherSha256Present=$hasPublisherSha256;SourceHost=$sourceHost;ArtifactHost=$artifactUri.Host;FinalHost=$finalUriObject.Host;AllowedHosts=$allowedHosts}
    }
    $sourceHttps=$null -ne $sourcePage -and $sourcePage.Scheme -ieq 'https' -and [string]::IsNullOrWhiteSpace($sourcePage.UserInfo) -and [string]::IsNullOrWhiteSpace($sourcePage.Fragment)
    $canonicalHttps=$null -ne $canonical -and $canonical.Scheme -ieq 'https' -and [string]::IsNullOrWhiteSpace($canonical.UserInfo) -and [string]::IsNullOrWhiteSpace($canonical.Fragment)
    $canonicalConsistent=$sourceHttps -and $canonicalHttps -and ((Test-WintainiumAcquisitionHostWithinTrustDomain -HostName $sourcePage.Host -TrustDomain $canonical.Host) -or (Test-WintainiumAcquisitionHostWithinTrustDomain -HostName $canonical.Host -TrustDomain $sourcePage.Host))
    $allowed=$sourceHttps -and $canonicalHttps -and $canonicalConsistent -and $finalHostAllowed
    $reasonCode=if(-not $sourceHttps){'OfficialHttpsSourceMissing'}elseif(-not $canonicalHttps){'CanonicalHttpsSourceMissing'}elseif(-not $canonicalConsistent){'SourceCanonicalMismatch'}elseif(-not $finalHostAllowed){'RedirectHostNotTrusted'}else{'OfficialHttpsSourceAuthorized'}
    $reason=if(-not $sourceHttps){'Reduced assurance requires a provider-declared HTTPS source page without credentials or fragments.'}elseif(-not $canonicalHttps){'Reduced assurance requires a manifest canonical source that is absolute HTTPS without credentials or fragments.'}elseif(-not $canonicalConsistent){'Provider source page does not match the manifest canonical source trust domain.'}elseif(-not $finalHostAllowed){'Final host is outside the source domain or explicit redirect-host allowlist.'}else{'Official HTTPS source policy authorizes acquisition; local hash is recorded separately.'}
    [pscustomobject][ordered]@{Allowed=$allowed;Mode=$mode;Decision=if($allowed){if($hasPublisherSha256){'PublisherEvidenceAcquisition'}else{'SourceTrustedAcquisition'}}else{'Rejected'};AssuranceLevel=if($hasPublisherSha256){'PublisherEvidencePendingVerification'}elseif($allowed){'OfficialHttpsSourceReducedAssurance'}else{'None'};ReasonCode=$reasonCode;Reason=$reason;PublisherSha256Present=$hasPublisherSha256;SourceHost=$sourceHost;ArtifactHost=$artifactUri.Host;FinalHost=$finalUriObject.Host;AllowedHosts=$allowedHosts}
}
){$hasPublisherSha256=$true;break}
            }
        }else{
            foreach($claim in @($hashes)){
                if($null -ne $claim -and $claim.PSObject.Properties['Algorithm'] -and [string]$claim.Algorithm -ieq 'SHA256' -and $claim.PSObject.Properties['Value'] -and [string]$claim.Value -match '^[0-9A-Fa-f]{64}
    $artifactUri=$null;$finalUriObject=$null
    if(-not [Uri]::TryCreate([string]$SelectedArtifact.Uri,[UriKind]::Absolute,[ref]$artifactUri) -or $artifactUri.Scheme -ine 'https' -or $artifactUri.UserInfo -or $artifactUri.Fragment){
        return [pscustomobject][ordered]@{Allowed=$false;Mode='InvalidSource';Decision='Rejected';AssuranceLevel='None';ReasonCode='ArtifactUriInvalid';Reason='Artifact source must be absolute HTTPS without credentials or fragments.';PublisherSha256Present=$hasPublisherSha256;SourceHost=$null;ArtifactHost=$null;FinalHost=$null;AllowedHosts=@()}
    }
    if(-not [Uri]::TryCreate($FinalUri,[UriKind]::Absolute,[ref]$finalUriObject) -or $finalUriObject.Scheme -ine 'https' -or $finalUriObject.UserInfo -or $finalUriObject.Fragment){
        return [pscustomobject][ordered]@{Allowed=$false;Mode='InvalidDestination';Decision='Rejected';AssuranceLevel='None';ReasonCode='FinalUriInvalid';Reason='Final destination must remain HTTPS without credentials or fragments.';PublisherSha256Present=$hasPublisherSha256;SourceHost=$null;ArtifactHost=$artifactUri.Host;FinalHost=$null;AllowedHosts=@()}
    }
    if($null -eq $Manifest){
        return [pscustomobject][ordered]@{Allowed=$true;Mode='PolicyNotSupplied';Decision='AcquisitionOnly';AssuranceLevel='Unclassified';ReasonCode='ManifestPolicyNotSupplied';Reason='No manifest policy was supplied; acquisition does not assert source trust.';PublisherSha256Present=$hasPublisherSha256;SourceHost=$null;ArtifactHost=$artifactUri.Host;FinalHost=$finalUriObject.Host;AllowedHosts=@()}
    }
    $manifestPolicy=$null
    if($Manifest.PSObject.Properties['Artifact'] -and $Manifest.Artifact.PSObject.Properties['acquisitionPolicy']){$manifestPolicy=$Manifest.Artifact.acquisitionPolicy}
    $mode=if($null -ne $manifestPolicy -and $manifestPolicy.PSObject.Properties['mode']){[string]$manifestPolicy.mode}else{'publisherEvidenceRequired'}
    if($mode -notin @('publisherEvidenceRequired','officialHttpsSourceAllowed')){
        return [pscustomobject][ordered]@{Allowed=$false;Mode=$mode;Decision='Rejected';AssuranceLevel='None';ReasonCode='AcquisitionPolicyInvalid';Reason='Unsupported acquisition policy mode.';PublisherSha256Present=$hasPublisherSha256;SourceHost=$null;ArtifactHost=$artifactUri.Host;FinalHost=$finalUriObject.Host;AllowedHosts=@()}
    }
    $sourcePage=$null
    if($SelectedArtifact.PSObject.Properties['SourcePageUri']){[void][Uri]::TryCreate([string]$SelectedArtifact.SourcePageUri,[UriKind]::Absolute,[ref]$sourcePage)}
    $canonical=$null
    if($Manifest.PSObject.Properties['Source'] -and $Manifest.Source.PSObject.Properties['canonicalUri']){[void][Uri]::TryCreate([string]$Manifest.Source.canonicalUri,[UriKind]::Absolute,[ref]$canonical)}
    $sourceHost=if($canonical -and $canonical.Scheme -ieq 'https'){$canonical.Host}elseif($sourcePage -and $sourcePage.Scheme -ieq 'https'){$sourcePage.Host}else{$null}
    $extraHosts=@()
    if($manifestPolicy -and $manifestPolicy.PSObject.Properties['trustedRedirectHosts']){$extraHosts=@($manifestPolicy.trustedRedirectHosts|ForEach-Object{([string]$_).Trim().TrimEnd('.').ToLowerInvariant()}|Where-Object{$_})}
    $allowedHosts=@($artifactUri.Host.ToLowerInvariant())
    if($sourcePage -and $sourcePage.Scheme -ieq 'https'){$allowedHosts+=$sourcePage.Host.ToLowerInvariant()}
    if($canonical -and $canonical.Scheme -ieq 'https'){$allowedHosts+=$canonical.Host.ToLowerInvariant()}
    $allowedHosts+=$extraHosts;$allowedHosts=@($allowedHosts|Sort-Object -Unique)
    $finalHostAllowed=($allowedHosts -contains $finalUriObject.Host.ToLowerInvariant()) -or ($sourceHost -and (Test-WintainiumAcquisitionHostWithinTrustDomain -HostName $finalUriObject.Host -TrustDomain $sourceHost))
    if($mode -eq 'publisherEvidenceRequired'){
        $allowed=$hasPublisherSha256 -and $finalHostAllowed
        $reasonCode=if(-not $hasPublisherSha256){'PublisherEvidenceRequired'}elseif(-not $finalHostAllowed){'RedirectHostNotTrusted'}else{'PublisherEvidencePresent'}
        $reason=if(-not $hasPublisherSha256){'Publisher SHA-256 is required; source-only acquisition is not authorized.'}elseif(-not $finalHostAllowed){'Final host is outside the declared source/artifact trust policy.'}else{'Publisher SHA-256 is present; verification remains mandatory.'}
        return [pscustomobject][ordered]@{Allowed=$allowed;Mode=$mode;Decision=if($allowed){'PublisherEvidenceAcquisition'}else{'Rejected'};AssuranceLevel=if($allowed){'PublisherEvidencePendingVerification'}else{'None'};ReasonCode=$reasonCode;Reason=$reason;PublisherSha256Present=$hasPublisherSha256;SourceHost=$sourceHost;ArtifactHost=$artifactUri.Host;FinalHost=$finalUriObject.Host;AllowedHosts=$allowedHosts}
    }
    $sourceHttps=$null -ne $sourcePage -and $sourcePage.Scheme -ieq 'https' -and [string]::IsNullOrWhiteSpace($sourcePage.UserInfo) -and [string]::IsNullOrWhiteSpace($sourcePage.Fragment)
    $canonicalHttps=$null -ne $canonical -and $canonical.Scheme -ieq 'https' -and [string]::IsNullOrWhiteSpace($canonical.UserInfo) -and [string]::IsNullOrWhiteSpace($canonical.Fragment)
    $canonicalConsistent=$sourceHttps -and $canonicalHttps -and ((Test-WintainiumAcquisitionHostWithinTrustDomain -HostName $sourcePage.Host -TrustDomain $canonical.Host) -or (Test-WintainiumAcquisitionHostWithinTrustDomain -HostName $canonical.Host -TrustDomain $sourcePage.Host))
    $allowed=$sourceHttps -and $canonicalHttps -and $canonicalConsistent -and $finalHostAllowed
    $reasonCode=if(-not $sourceHttps){'OfficialHttpsSourceMissing'}elseif(-not $canonicalHttps){'CanonicalHttpsSourceMissing'}elseif(-not $canonicalConsistent){'SourceCanonicalMismatch'}elseif(-not $finalHostAllowed){'RedirectHostNotTrusted'}else{'OfficialHttpsSourceAuthorized'}
    $reason=if(-not $sourceHttps){'Reduced assurance requires a provider-declared HTTPS source page without credentials or fragments.'}elseif(-not $canonicalHttps){'Reduced assurance requires a manifest canonical source that is absolute HTTPS without credentials or fragments.'}elseif(-not $canonicalConsistent){'Provider source page does not match the manifest canonical source trust domain.'}elseif(-not $finalHostAllowed){'Final host is outside the source domain or explicit redirect-host allowlist.'}else{'Official HTTPS source policy authorizes acquisition; local hash is recorded separately.'}
    [pscustomobject][ordered]@{Allowed=$allowed;Mode=$mode;Decision=if($allowed){if($hasPublisherSha256){'PublisherEvidenceAcquisition'}else{'SourceTrustedAcquisition'}}else{'Rejected'};AssuranceLevel=if($hasPublisherSha256){'PublisherEvidencePendingVerification'}elseif($allowed){'OfficialHttpsSourceReducedAssurance'}else{'None'};ReasonCode=$reasonCode;Reason=$reason;PublisherSha256Present=$hasPublisherSha256;SourceHost=$sourceHost;ArtifactHost=$artifactUri.Host;FinalHost=$finalUriObject.Host;AllowedHosts=$allowedHosts}
}
){$hasPublisherSha256=$true;break}
            }
        }
    }
    $artifactUri=$null;$finalUriObject=$null
    if(-not [Uri]::TryCreate([string]$SelectedArtifact.Uri,[UriKind]::Absolute,[ref]$artifactUri) -or $artifactUri.Scheme -ine 'https' -or $artifactUri.UserInfo -or $artifactUri.Fragment){
        return [pscustomobject][ordered]@{Allowed=$false;Mode='InvalidSource';Decision='Rejected';AssuranceLevel='None';ReasonCode='ArtifactUriInvalid';Reason='Artifact source must be absolute HTTPS without credentials or fragments.';PublisherSha256Present=$hasPublisherSha256;SourceHost=$null;ArtifactHost=$null;FinalHost=$null;AllowedHosts=@()}
    }
    if(-not [Uri]::TryCreate($FinalUri,[UriKind]::Absolute,[ref]$finalUriObject) -or $finalUriObject.Scheme -ine 'https' -or $finalUriObject.UserInfo -or $finalUriObject.Fragment){
        return [pscustomobject][ordered]@{Allowed=$false;Mode='InvalidDestination';Decision='Rejected';AssuranceLevel='None';ReasonCode='FinalUriInvalid';Reason='Final destination must remain HTTPS without credentials or fragments.';PublisherSha256Present=$hasPublisherSha256;SourceHost=$null;ArtifactHost=$artifactUri.Host;FinalHost=$null;AllowedHosts=@()}
    }
    if($null -eq $Manifest){
        return [pscustomobject][ordered]@{Allowed=$true;Mode='PolicyNotSupplied';Decision='AcquisitionOnly';AssuranceLevel='Unclassified';ReasonCode='ManifestPolicyNotSupplied';Reason='No manifest policy was supplied; acquisition does not assert source trust.';PublisherSha256Present=$hasPublisherSha256;SourceHost=$null;ArtifactHost=$artifactUri.Host;FinalHost=$finalUriObject.Host;AllowedHosts=@()}
    }
    $manifestPolicy=$null
    if($Manifest.PSObject.Properties['Artifact'] -and $Manifest.Artifact.PSObject.Properties['acquisitionPolicy']){$manifestPolicy=$Manifest.Artifact.acquisitionPolicy}
    $mode=if($null -ne $manifestPolicy -and $manifestPolicy.PSObject.Properties['mode']){[string]$manifestPolicy.mode}else{'publisherEvidenceRequired'}
    if($mode -notin @('publisherEvidenceRequired','officialHttpsSourceAllowed')){
        return [pscustomobject][ordered]@{Allowed=$false;Mode=$mode;Decision='Rejected';AssuranceLevel='None';ReasonCode='AcquisitionPolicyInvalid';Reason='Unsupported acquisition policy mode.';PublisherSha256Present=$hasPublisherSha256;SourceHost=$null;ArtifactHost=$artifactUri.Host;FinalHost=$finalUriObject.Host;AllowedHosts=@()}
    }
    $sourcePage=$null
    if($SelectedArtifact.PSObject.Properties['SourcePageUri']){[void][Uri]::TryCreate([string]$SelectedArtifact.SourcePageUri,[UriKind]::Absolute,[ref]$sourcePage)}
    $canonical=$null
    if($Manifest.PSObject.Properties['Source'] -and $Manifest.Source.PSObject.Properties['canonicalUri']){[void][Uri]::TryCreate([string]$Manifest.Source.canonicalUri,[UriKind]::Absolute,[ref]$canonical)}
    $sourceHost=if($canonical -and $canonical.Scheme -ieq 'https'){$canonical.Host}elseif($sourcePage -and $sourcePage.Scheme -ieq 'https'){$sourcePage.Host}else{$null}
    $extraHosts=@()
    if($manifestPolicy -and $manifestPolicy.PSObject.Properties['trustedRedirectHosts']){$extraHosts=@($manifestPolicy.trustedRedirectHosts|ForEach-Object{([string]$_).Trim().TrimEnd('.').ToLowerInvariant()}|Where-Object{$_})}
    $allowedHosts=@($artifactUri.Host.ToLowerInvariant())
    if($sourcePage -and $sourcePage.Scheme -ieq 'https'){$allowedHosts+=$sourcePage.Host.ToLowerInvariant()}
    if($canonical -and $canonical.Scheme -ieq 'https'){$allowedHosts+=$canonical.Host.ToLowerInvariant()}
    $allowedHosts+=$extraHosts;$allowedHosts=@($allowedHosts|Sort-Object -Unique)
    $finalHostAllowed=($allowedHosts -contains $finalUriObject.Host.ToLowerInvariant()) -or ($sourceHost -and (Test-WintainiumAcquisitionHostWithinTrustDomain -HostName $finalUriObject.Host -TrustDomain $sourceHost))
    if($mode -eq 'publisherEvidenceRequired'){
        $allowed=$hasPublisherSha256 -and $finalHostAllowed
        $reasonCode=if(-not $hasPublisherSha256){'PublisherEvidenceRequired'}elseif(-not $finalHostAllowed){'RedirectHostNotTrusted'}else{'PublisherEvidencePresent'}
        $reason=if(-not $hasPublisherSha256){'Publisher SHA-256 is required; source-only acquisition is not authorized.'}elseif(-not $finalHostAllowed){'Final host is outside the declared source/artifact trust policy.'}else{'Publisher SHA-256 is present; verification remains mandatory.'}
        return [pscustomobject][ordered]@{Allowed=$allowed;Mode=$mode;Decision=if($allowed){'PublisherEvidenceAcquisition'}else{'Rejected'};AssuranceLevel=if($allowed){'PublisherEvidencePendingVerification'}else{'None'};ReasonCode=$reasonCode;Reason=$reason;PublisherSha256Present=$hasPublisherSha256;SourceHost=$sourceHost;ArtifactHost=$artifactUri.Host;FinalHost=$finalUriObject.Host;AllowedHosts=$allowedHosts}
    }
    $sourceHttps=$null -ne $sourcePage -and $sourcePage.Scheme -ieq 'https' -and [string]::IsNullOrWhiteSpace($sourcePage.UserInfo) -and [string]::IsNullOrWhiteSpace($sourcePage.Fragment)
    $canonicalHttps=$null -ne $canonical -and $canonical.Scheme -ieq 'https' -and [string]::IsNullOrWhiteSpace($canonical.UserInfo) -and [string]::IsNullOrWhiteSpace($canonical.Fragment)
    $canonicalConsistent=$sourceHttps -and $canonicalHttps -and ((Test-WintainiumAcquisitionHostWithinTrustDomain -HostName $sourcePage.Host -TrustDomain $canonical.Host) -or (Test-WintainiumAcquisitionHostWithinTrustDomain -HostName $canonical.Host -TrustDomain $sourcePage.Host))
    $allowed=$sourceHttps -and $canonicalHttps -and $canonicalConsistent -and $finalHostAllowed
    $reasonCode=if(-not $sourceHttps){'OfficialHttpsSourceMissing'}elseif(-not $canonicalHttps){'CanonicalHttpsSourceMissing'}elseif(-not $canonicalConsistent){'SourceCanonicalMismatch'}elseif(-not $finalHostAllowed){'RedirectHostNotTrusted'}else{'OfficialHttpsSourceAuthorized'}
    $reason=if(-not $sourceHttps){'Reduced assurance requires a provider-declared HTTPS source page without credentials or fragments.'}elseif(-not $canonicalHttps){'Reduced assurance requires a manifest canonical source that is absolute HTTPS without credentials or fragments.'}elseif(-not $canonicalConsistent){'Provider source page does not match the manifest canonical source trust domain.'}elseif(-not $finalHostAllowed){'Final host is outside the source domain or explicit redirect-host allowlist.'}else{'Official HTTPS source policy authorizes acquisition; local hash is recorded separately.'}
    [pscustomobject][ordered]@{Allowed=$allowed;Mode=$mode;Decision=if($allowed){if($hasPublisherSha256){'PublisherEvidenceAcquisition'}else{'SourceTrustedAcquisition'}}else{'Rejected'};AssuranceLevel=if($hasPublisherSha256){'PublisherEvidencePendingVerification'}elseif($allowed){'OfficialHttpsSourceReducedAssurance'}else{'None'};ReasonCode=$reasonCode;Reason=$reason;PublisherSha256Present=$hasPublisherSha256;SourceHost=$sourceHost;ArtifactHost=$artifactUri.Host;FinalHost=$finalUriObject.Host;AllowedHosts=$allowedHosts}
}

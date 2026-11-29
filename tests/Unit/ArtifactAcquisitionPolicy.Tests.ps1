$modulePath = Join-Path $PSScriptRoot '..\..\core\Wintainium.Core\Wintainium.Core.psd1'
Import-Module $modulePath -Force

Describe 'Artifact acquisition policy' {
    BeforeEach {
        $artifact = [pscustomobject]@{
            Uri = 'https://downloads.vendor.example/package.exe'
            SourcePageUri = 'https://vendor.example/downloads'
            Hashes = @()
        }
        $manifest = [pscustomobject]@{
            Source = [pscustomobject]@{ canonicalUri = 'https://vendor.example/' }
            Artifact = [pscustomobject]@{
                acquisitionPolicy = [pscustomobject]@{ mode = 'publisherEvidenceRequired'; trustedRedirectHosts = @() }
            }
        }
    }

    It 'defaults to requiring publisher SHA-256 evidence when a manifest policy is present' {
        $result = InModuleScope Wintainium.Core -Parameters @{ Manifest=$manifest; Artifact=$artifact } {
            param($Manifest,$Artifact)
            Resolve-WintainiumArtifactAcquisitionPolicy -Manifest $Manifest -SelectedArtifact $Artifact -FinalUri $Artifact.Uri
        }
        $result.Allowed | Should -BeFalse
        $result.Decision | Should -Be 'Rejected'
        $result.ReasonCode | Should -Be 'PublisherEvidenceRequired'
    }

    It 'allows acquisition with a valid publisher hash claim but leaves verification pending' {
        $artifact.Hashes = @([pscustomobject]@{ Algorithm='SHA256'; Value=('A' * 64) })
        $result = InModuleScope Wintainium.Core -Parameters @{ Manifest=$manifest; Artifact=$artifact } {
            param($Manifest,$Artifact)
            Resolve-WintainiumArtifactAcquisitionPolicy -Manifest $Manifest -SelectedArtifact $Artifact -FinalUri $Artifact.Uri
        }
        $result.Allowed | Should -BeTrue
        $result.Decision | Should -Be 'PublisherEvidenceAcquisition'
        $result.AssuranceLevel | Should -Be 'PublisherEvidencePendingVerification'
    }

    It 'rejects malformed publisher hash claims' {
        $artifact.Hashes = @([pscustomobject]@{ Algorithm='SHA256'; Value=('A' * 63) })
        $result = InModuleScope Wintainium.Core -Parameters @{ Manifest=$manifest; Artifact=$artifact } {
            param($Manifest,$Artifact)
            Resolve-WintainiumArtifactAcquisitionPolicy -Manifest $Manifest -SelectedArtifact $Artifact -FinalUri $Artifact.Uri
        }
        $result.Allowed | Should -BeFalse
    }

    It 'allows reduced assurance only when explicitly configured and source page is HTTPS' {
        $manifest.Artifact.acquisitionPolicy.mode = 'officialHttpsSourceAllowed'
        $result = InModuleScope Wintainium.Core -Parameters @{ Manifest=$manifest; Artifact=$artifact } {
            param($Manifest,$Artifact)
            Resolve-WintainiumArtifactAcquisitionPolicy -Manifest $Manifest -SelectedArtifact $Artifact -FinalUri $Artifact.Uri
        }
        $result.Allowed | Should -BeTrue
        $result.Decision | Should -Be 'SourceTrustedAcquisition'
        $result.AssuranceLevel | Should -Be 'OfficialHttpsSourceReducedAssurance'
    }

    It 'rejects reduced-assurance mode when the provider source page is absent' {
        $manifest.Artifact.acquisitionPolicy.mode = 'officialHttpsSourceAllowed'
        $artifact.SourcePageUri = $null
        $result = InModuleScope Wintainium.Core -Parameters @{ Manifest=$manifest; Artifact=$artifact } {
            param($Manifest,$Artifact)
            Resolve-WintainiumArtifactAcquisitionPolicy -Manifest $Manifest -SelectedArtifact $Artifact -FinalUri $Artifact.Uri
        }
        $result.Allowed | Should -BeFalse
        $result.ReasonCode | Should -Be 'OfficialHttpsSourceMissing'
    }

    It 'rejects reduced-assurance mode when source and canonical domains conflict' {
        $manifest.Artifact.acquisitionPolicy.mode = 'officialHttpsSourceAllowed'
        $artifact.SourcePageUri = 'https://unrelated.example/download'
        $result = InModuleScope Wintainium.Core -Parameters @{ Manifest=$manifest; Artifact=$artifact } {
            param($Manifest,$Artifact)
            Resolve-WintainiumArtifactAcquisitionPolicy -Manifest $Manifest -SelectedArtifact $Artifact -FinalUri $Artifact.Uri
        }
        $result.Allowed | Should -BeFalse
        $result.ReasonCode | Should -Be 'SourceCanonicalMismatch'
    }

    It 'rejects redirect hosts outside the declared trust domain' {
        $manifest.Artifact.acquisitionPolicy.mode = 'officialHttpsSourceAllowed'
        $result = InModuleScope Wintainium.Core -Parameters @{ Manifest=$manifest; Artifact=$artifact; Final='https://evilvendor.example/package.exe' } {
            param($Manifest,$Artifact,$Final)
            Resolve-WintainiumArtifactAcquisitionPolicy -Manifest $Manifest -SelectedArtifact $Artifact -FinalUri $Final
        }
        $result.Allowed | Should -BeFalse
        $result.ReasonCode | Should -Be 'RedirectHostNotTrusted'
    }

    It 'allows a specifically allowlisted HTTPS redirect host' {
        $manifest.Artifact.acquisitionPolicy.mode = 'officialHttpsSourceAllowed'
        $manifest.Artifact.acquisitionPolicy.trustedRedirectHosts = @('cdn.external.example')
        $result = InModuleScope Wintainium.Core -Parameters @{ Manifest=$manifest; Artifact=$artifact; Final='https://cdn.external.example/package.exe' } {
            param($Manifest,$Artifact,$Final)
            Resolve-WintainiumArtifactAcquisitionPolicy -Manifest $Manifest -SelectedArtifact $Artifact -FinalUri $Final
        }
        $result.Allowed | Should -BeTrue
        $result.AllowedHosts | Should -Contain 'cdn.external.example'
    }

    It 'allows subdomains of an explicitly trusted redirect domain' {
        $manifest.Artifact.acquisitionPolicy.mode = 'officialHttpsSourceAllowed'
        $manifest.Artifact.acquisitionPolicy.trustedRedirectHosts = @('dl.sourceforge.net')
        $result = InModuleScope Wintainium.Core -Parameters @{ Manifest=$manifest; Artifact=$artifact; Final='https://gigenet.dl.sourceforge.net/project/example/package.exe' } {
            param($Manifest,$Artifact,$Final)
            Resolve-WintainiumArtifactAcquisitionPolicy -Manifest $Manifest -SelectedArtifact $Artifact -FinalUri $Final
        }
        $result.Allowed | Should -BeTrue
        $result.AllowedHosts | Should -Contain 'dl.sourceforge.net'
    }

    It 'does not accept a lookalike suffix as part of the source trust domain' {
        $result = InModuleScope Wintainium.Core -Parameters @{ HostName='vendor.example.attacker.test'; Domain='vendor.example' } {
            param($HostName,$Domain)
            Test-WintainiumAcquisitionHostWithinTrustDomain -HostName $HostName -TrustDomain $Domain
        }
        $result | Should -BeFalse
    }

    It 'rejects non-HTTPS artifact sources and final destinations' {
        $artifact.Uri = 'http://vendor.example/package.exe'
        $result = InModuleScope Wintainium.Core -Parameters @{ Manifest=$manifest; Artifact=$artifact } {
            param($Manifest,$Artifact)
            Resolve-WintainiumArtifactAcquisitionPolicy -Manifest $Manifest -SelectedArtifact $Artifact -FinalUri 'https://vendor.example/package.exe'
        }
        $result.Allowed | Should -BeFalse
        $result.ReasonCode | Should -Be 'ArtifactUriInvalid'
    }

    It 'keeps acquisition unclassified when no manifest policy is supplied' {
        $result = InModuleScope Wintainium.Core -Parameters @{ Artifact=$artifact } {
            param($Artifact)
            Resolve-WintainiumArtifactAcquisitionPolicy -Manifest $null -SelectedArtifact $Artifact -FinalUri $Artifact.Uri
        }
        $result.Allowed | Should -BeTrue
        $result.Decision | Should -Be 'AcquisitionOnly'
        $result.AssuranceLevel | Should -Be 'Unclassified'
    }
    It 'requires the manifest canonical source to be HTTPS for reduced assurance' {
        $manifest.Artifact.acquisitionPolicy.mode = 'officialHttpsSourceAllowed'
        $manifest.Source.canonicalUri = 'http://vendor.example/'
        $result = InModuleScope Wintainium.Core -Parameters @{ Manifest=$manifest; Artifact=$artifact } {
            param($Manifest,$Artifact)
            Resolve-WintainiumArtifactAcquisitionPolicy -Manifest $Manifest -SelectedArtifact $Artifact -FinalUri $Artifact.Uri
        }
        $result.Allowed | Should -BeFalse
        $result.ReasonCode | Should -Be 'CanonicalHttpsSourceMissing'
    }

    It 'rejects source pages containing credentials or fragments' {
        $manifest.Artifact.acquisitionPolicy.mode = 'officialHttpsSourceAllowed'
        $artifact.SourcePageUri = 'https://user:pass@vendor.example/download#fragment'
        $result = InModuleScope Wintainium.Core -Parameters @{ Manifest=$manifest; Artifact=$artifact } {
            param($Manifest,$Artifact)
            Resolve-WintainiumArtifactAcquisitionPolicy -Manifest $Manifest -SelectedArtifact $Artifact -FinalUri $Artifact.Uri
        }
        $result.Allowed | Should -BeFalse
        $result.ReasonCode | Should -Be 'OfficialHttpsSourceMissing'
    }


    It 'rejects artifact URLs with fragments' {
        $artifact.Uri = 'https://vendor.example/package.exe#download'
        $result = InModuleScope Wintainium.Core -Parameters @{ Manifest=$manifest; Artifact=$artifact } {
            param($Manifest,$Artifact)
            Resolve-WintainiumArtifactAcquisitionPolicy -Manifest $Manifest -SelectedArtifact $Artifact -FinalUri $Artifact.Uri
        }
        $result.Allowed | Should -BeFalse
        $result.ReasonCode | Should -Be 'ArtifactUriInvalid'
    }


    It 'recognizes dictionary SHA256 metadata as publisher evidence pending verification' {
        $artifact.Hashes = @{ sha256 = ('B' * 64) }
        $result = InModuleScope Wintainium.Core -Parameters @{ Manifest=$manifest; Artifact=$artifact } {
            param($Manifest,$Artifact)
            Resolve-WintainiumArtifactAcquisitionPolicy -Manifest $Manifest -SelectedArtifact $Artifact -FinalUri $Artifact.Uri
        }
        $result.Allowed | Should -BeTrue
        $result.Decision | Should -Be 'PublisherEvidenceAcquisition'
        $result.AssuranceLevel | Should -Be 'PublisherEvidencePendingVerification'
        $result.PublisherSha256Present | Should -BeTrue
    }

}

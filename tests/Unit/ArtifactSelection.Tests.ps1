$testRoot = Split-Path -Parent $PSScriptRoot
$modulePath = Join-Path (Split-Path -Parent $testRoot) 'core/Wintainium.Core/Wintainium.Core.psd1'
Import-Module $modulePath -Force

Describe 'Wintainium artifact selection' {
    It 'prefers an exact architecture over neutral' {
        $artifacts=@([pscustomobject]@{ Uri='https://example.test/neutral.msi'; Format='msi'; Architecture='neutral' },[pscustomobject]@{ Uri='https://example.test/x64.msi'; Format='msi'; Architecture='x64' })
        $release=[pscustomobject]@{ ReleaseId='release-2.0.0'; Version='2.0.0'; Channel='stable'; Artifacts=$artifacts }
        $manifest=[pscustomobject]@{ artifact=[pscustomobject]@{ formats=@('msi','exe'); architectures=@('x64','neutral'); allowUnknownArchitecture=$false } }
        $result=InModuleScope Wintainium.Core -Parameters @{Release=$release;Manifest=$manifest;MachineArchitecture='x64'} { param($Release,$Manifest,$MachineArchitecture) Select-WintainiumArtifact -Release $Release -Manifest $Manifest -MachineArchitecture $MachineArchitecture }
        $result.SelectedArtifact.Uri | Should -Be 'https://example.test/x64.msi'
    }

    It 'uses the environment machine architecture rather than a conflicting legacy argument' {
        $artifacts=@([pscustomobject]@{ Uri='https://example.test/app.x64.msi'; Format='msi'; Architecture='x64' },[pscustomobject]@{ Uri='https://example.test/app.arm64.msi'; Format='msi'; Architecture='arm64' })
        $release=[pscustomobject]@{ ReleaseId='release-2.0.0'; Version='2.0.0'; Channel='stable'; Artifacts=$artifacts }
        $manifest=[pscustomobject]@{ artifact=[pscustomobject]@{ formats=@('msi'); architectures=@('x64','arm64'); allowUnknownArchitecture=$false } }
        $environment=[pscustomobject]@{ MachineArchitecture='arm64' }
        $result=InModuleScope Wintainium.Core -Parameters @{Release=$release;Manifest=$manifest;MachineArchitecture='x64';Environment=$environment} {
            param($Release,$Manifest,$MachineArchitecture,$Environment)
            Select-WintainiumArtifact -Release $Release -Manifest $Manifest -MachineArchitecture $MachineArchitecture -Environment $Environment
        }
        $result.SelectedArtifact.Uri | Should -Be 'https://example.test/app.arm64.msi'
    }

    It 'uses manifest format order after architecture compatibility' {
        $artifacts=@([pscustomobject]@{ Uri='https://example.test/app.exe'; Format='exe'; Architecture='x64' },[pscustomobject]@{ Uri='https://example.test/app.msi'; Format='msi'; Architecture='x64' })
        $release=[pscustomobject]@{ ReleaseId='release-2.0.0'; Version='2.0.0'; Channel='stable'; Artifacts=$artifacts }
        $manifest=[pscustomobject]@{ artifact=[pscustomobject]@{ formats=@('msi','exe'); architectures=@('x64','neutral'); allowUnknownArchitecture=$false } }
        $result=InModuleScope Wintainium.Core -Parameters @{Release=$release;Manifest=$manifest;MachineArchitecture='x64'} { param($Release,$Manifest,$MachineArchitecture) Select-WintainiumArtifact -Release $Release -Manifest $Manifest -MachineArchitecture $MachineArchitecture }
        $result.SelectedArtifact.Uri | Should -Be 'https://example.test/app.msi'
    }

    It 'uses input order as the final deterministic tie breaker' {
        $artifacts=@([pscustomobject]@{ Uri='https://example.test/first.msi'; Format='msi'; Architecture='x64' },[pscustomobject]@{ Uri='https://example.test/second.msi'; Format='msi'; Architecture='x64' })
        $release=[pscustomobject]@{ ReleaseId='release-2.0.0'; Version='2.0.0'; Channel='stable'; Artifacts=$artifacts }
        $manifest=[pscustomobject]@{ artifact=[pscustomobject]@{ formats=@('msi','exe'); architectures=@('x64','neutral'); allowUnknownArchitecture=$false } }
        $result=InModuleScope Wintainium.Core -Parameters @{Release=$release;Manifest=$manifest;MachineArchitecture='x64'} { param($Release,$Manifest,$MachineArchitecture) Select-WintainiumArtifact -Release $Release -Manifest $Manifest -MachineArchitecture $MachineArchitecture }
        $result.SelectedArtifact.Uri | Should -Be 'https://example.test/first.msi'
    }

    It 'returns no selection when no artifact is eligible' {
        $artifacts=@([pscustomobject]@{ Uri='https://example.test/app.x86.msi'; Format='msi'; Architecture='x86' })
        $release=[pscustomobject]@{ ReleaseId='release-2.0.0'; Version='2.0.0'; Channel='stable'; Artifacts=$artifacts }
        $manifest=[pscustomobject]@{ artifact=[pscustomobject]@{ formats=@('msi','exe'); architectures=@('x64','neutral'); allowUnknownArchitecture=$false } }
        $result=InModuleScope Wintainium.Core -Parameters @{Release=$release;Manifest=$manifest;MachineArchitecture='x64'} { param($Release,$Manifest,$MachineArchitecture) Select-WintainiumArtifact -Release $Release -Manifest $Manifest -MachineArchitecture $MachineArchitecture }
        $result.SelectedArtifact | Should -BeNullOrEmpty
        @($result.Observations).Count | Should -Be 1
        $result.Observations[0].ReasonCode | Should -Be 'ArchitectureIncompatible'
    }

    It 'retains all observations while selecting one artifact' {
        $artifacts=@([pscustomobject]@{ Uri='https://example.test/app.zip'; Format='zip'; Architecture='x64' },[pscustomobject]@{ Uri='https://example.test/app.msi'; Format='msi'; Architecture='x64' })
        $release=[pscustomobject]@{ ReleaseId='release-2.0.0'; Version='2.0.0'; Channel='stable'; Artifacts=$artifacts }
        $manifest=[pscustomobject]@{ artifact=[pscustomobject]@{ formats=@('msi','exe'); architectures=@('x64','neutral'); allowUnknownArchitecture=$false } }
        $result=InModuleScope Wintainium.Core -Parameters @{Release=$release;Manifest=$manifest;MachineArchitecture='x64'} { param($Release,$Manifest,$MachineArchitecture) Select-WintainiumArtifact -Release $Release -Manifest $Manifest -MachineArchitecture $MachineArchitecture }
        @($result.Observations).Count | Should -Be 2
        $result.Observations[0].Eligible | Should -BeFalse
        $result.SelectedArtifact.Uri | Should -Be 'https://example.test/app.msi'
        $result.IsDeterministic | Should -BeTrue
    }

    It 'handles a release with no artifacts deterministically' {
        $release=[pscustomobject]@{ ReleaseId='release-2.0.0'; Version='2.0.0'; Channel='stable'; Artifacts=@() }
        $manifest=[pscustomobject]@{ artifact=[pscustomobject]@{ formats=@('msi','exe'); architectures=@('x64','neutral'); allowUnknownArchitecture=$false } }
        $result=InModuleScope Wintainium.Core -Parameters @{Release=$release;Manifest=$manifest;MachineArchitecture='x64'} { param($Release,$Manifest,$MachineArchitecture) Select-WintainiumArtifact -Release $Release -Manifest $Manifest -MachineArchitecture $MachineArchitecture }
        $result.SelectedArtifact | Should -BeNullOrEmpty
        @($result.Observations).Count | Should -Be 0
        $result.IsDeterministic | Should -BeTrue
    }

    It 'prefers exact architecture over a higher-priority format' {
        $artifacts=@([pscustomobject]@{ Uri='https://example.test/app.msi'; Format='msi'; Architecture='neutral' },[pscustomobject]@{ Uri='https://example.test/app.exe'; Format='exe'; Architecture='x64' })
        $release=[pscustomobject]@{ ReleaseId='release-2.0.0'; Version='2.0.0'; Channel='stable'; Artifacts=$artifacts }
        $manifest=[pscustomobject]@{ artifact=[pscustomobject]@{ formats=@('msi','exe'); architectures=@('x64','neutral'); allowUnknownArchitecture=$false } }
        $result=InModuleScope Wintainium.Core -Parameters @{Release=$release;Manifest=$manifest;MachineArchitecture='x64'} { param($Release,$Manifest,$MachineArchitecture) Select-WintainiumArtifact -Release $Release -Manifest $Manifest -MachineArchitecture $MachineArchitecture }
        $result.SelectedArtifact.Uri | Should -Be 'https://example.test/app.exe'
    }

    It 'selects an explicitly allowed unknown architecture only after exact and neutral candidates' {
        $artifacts=@([pscustomobject]@{ Uri='https://example.test/app.unknown.msi'; Format='msi'; Architecture='unknown' })
        $release=[pscustomobject]@{ ReleaseId='release-2.0.0'; Version='2.0.0'; Channel='stable'; Artifacts=$artifacts }
        $manifest=[pscustomobject]@{ artifact=[pscustomobject]@{ formats=@('msi','exe'); architectures=@('x64','neutral'); allowUnknownArchitecture=$true } }
        $result=InModuleScope Wintainium.Core -Parameters @{Release=$release;Manifest=$manifest;MachineArchitecture='x64'} { param($Release,$Manifest,$MachineArchitecture) Select-WintainiumArtifact -Release $Release -Manifest $Manifest -MachineArchitecture $MachineArchitecture }
        $result.SelectedArtifact.Uri | Should -Be 'https://example.test/app.unknown.msi'
    }
    It 'does not let a preferred EXE outrank a compatible MSI when EXE architecture is incompatible' {
        $artifacts=@(
            [pscustomobject]@{ Uri='https://example.test/app.x64.msi'; Format='msi'; Architecture='x64' },
            [pscustomobject]@{ Uri='https://example.test/app.arm64.exe'; Format='exe'; Architecture='arm64' }
        )
        $release=[pscustomobject]@{ ReleaseId='release-2.0.0'; Version='2.0.0'; Channel='stable'; Artifacts=$artifacts }
        $manifest=[pscustomobject]@{ artifact=[pscustomobject]@{ formats=@('exe','msi'); architectures=@('x64','neutral','arm64'); allowUnknownArchitecture=$false } }
        $result=InModuleScope Wintainium.Core -Parameters @{Release=$release;Manifest=$manifest;MachineArchitecture='x64'} {
            param($Release,$Manifest,$MachineArchitecture)
            Select-WintainiumArtifact -Release $Release -Manifest $Manifest -MachineArchitecture $MachineArchitecture
        }
        $result.SelectedArtifact.Uri | Should -Be 'https://example.test/app.x64.msi'
        $result.Observations[1].ReasonCode | Should -Be 'ArchitectureIncompatible'
    }

    It 'does not select a preferred EXE when no artifact is compatible' {
        $artifacts=@(
            [pscustomobject]@{ Uri='https://example.test/app.arm64.exe'; Format='exe'; Architecture='arm64' },
            [pscustomobject]@{ Uri='https://example.test/app.x86.msi'; Format='msi'; Architecture='x86' }
        )
        $release=[pscustomobject]@{ ReleaseId='release-2.0.0'; Version='2.0.0'; Channel='stable'; Artifacts=$artifacts }
        $manifest=[pscustomobject]@{ artifact=[pscustomobject]@{ formats=@('exe','msi'); architectures=@('x64','neutral','arm64','x86'); allowUnknownArchitecture=$false } }
        $result=InModuleScope Wintainium.Core -Parameters @{Release=$release;Manifest=$manifest;MachineArchitecture='x64'} {
            param($Release,$Manifest,$MachineArchitecture)
            Select-WintainiumArtifact -Release $Release -Manifest $Manifest -MachineArchitecture $MachineArchitecture
        }
        $result.SelectedArtifact | Should -BeNullOrEmpty
        @($result.Observations | Where-Object Eligible).Count | Should -Be 0
    }

    It 'keeps a compatible EXE ahead of a compatible MSI when both share the same architecture' {
        $artifacts=@(
            [pscustomobject]@{ Uri='https://example.test/app.msi'; Format='msi'; Architecture='x64' },
            [pscustomobject]@{ Uri='https://example.test/app.exe'; Format='exe'; Architecture='x64' }
        )
        $release=[pscustomobject]@{ ReleaseId='release-2.0.0'; Version='2.0.0'; Channel='stable'; Artifacts=$artifacts }
        $manifest=[pscustomobject]@{ artifact=[pscustomobject]@{ formats=@('exe','msi'); architectures=@('x64','neutral'); allowUnknownArchitecture=$false } }
        $result=InModuleScope Wintainium.Core -Parameters @{Release=$release;Manifest=$manifest;MachineArchitecture='x64'} {
            param($Release,$Manifest,$MachineArchitecture)
            Select-WintainiumArtifact -Release $Release -Manifest $Manifest -MachineArchitecture $MachineArchitecture
        }
        $result.SelectedArtifact.Uri | Should -Be 'https://example.test/app.exe'
    }

    It 'honors an explicit manifest format constraint over the default EXE preference' {
        $artifacts=@(
            [pscustomobject]@{ Uri='https://example.test/app.exe'; Format='exe'; Architecture='x64' },
            [pscustomobject]@{ Uri='https://example.test/app.msi'; Format='msi'; Architecture='x64' }
        )
        $release=[pscustomobject]@{ ReleaseId='release-2.0.0'; Version='2.0.0'; Channel='stable'; Artifacts=$artifacts }
        $manifest=[pscustomobject]@{ artifact=[pscustomobject]@{ formats=@('msi'); architectures=@('x64','neutral'); allowUnknownArchitecture=$false } }
        $result=InModuleScope Wintainium.Core -Parameters @{Release=$release;Manifest=$manifest;MachineArchitecture='x64'} {
            param($Release,$Manifest,$MachineArchitecture)
            Select-WintainiumArtifact -Release $Release -Manifest $Manifest -MachineArchitecture $MachineArchitecture
        }
        $result.SelectedArtifact.Uri | Should -Be 'https://example.test/app.msi'
        $result.Observations[0].ReasonCode | Should -Be 'FormatNotPermitted'
    }

    It 'admits an unknown-architecture artifact for controlled inspection only under explicit official HTTPS source policy' {
        $artifact=[pscustomobject]@{
            Uri='https://download.example.test/setup.exe'
            SourcePageUri='https://official.example.test/download'
            Format='exe'
            Architecture='unknown'
            FileName='setup.exe'
        }
        $release=[pscustomobject]@{ReleaseId='release-2.0.0';Version='2.0.0';Channel='stable';Artifacts=@($artifact)}
        $manifest=[pscustomobject]@{
            Source=[pscustomobject]@{canonicalUri='https://official.example.test/'}
            artifact=[pscustomobject]@{
                formats=@('exe');architectures=@('x64','neutral');allowUnknownArchitecture=$false
                acquisitionPolicy=[pscustomobject]@{mode='officialHttpsSourceAllowed';trustedRedirectHosts=@()}
                authenticodePolicy=[pscustomobject]@{trustedSignerThumbprints=@('E5F90D30C99E27898EC4DB985AAC96130AAB93AE')}
            }
        }
        $result=InModuleScope Wintainium.Core -Parameters @{Release=$release;Manifest=$manifest;MachineArchitecture='x64'} {
            param($Release,$Manifest,$MachineArchitecture)
            Select-WintainiumArtifact -Release $Release -Manifest $Manifest -MachineArchitecture $MachineArchitecture
        }
        $result.SelectedArtifact | Should -Not -BeNullOrEmpty
        $result.SelectedArtifact.ArchitectureInspectionRequired | Should -BeTrue
        $result.SelectedArtifact.ArchitectureInspectionAssurance | Should -Be 'AuthenticodeSignerPinPendingVerification'
        $result.Observations[0].ReasonCode | Should -Be 'ArchitectureInspectionRequired'
    }

    It 'does not admit checksumless unknown architecture without a trusted Authenticode signer pin' {
        $artifact=[pscustomobject]@{
            Uri='https://download.example.test/setup.exe'
            SourcePageUri='https://official.example.test/download'
            Format='exe'
            Architecture='unknown'
            FileName='setup.exe'
        }
        $release=[pscustomobject]@{ReleaseId='release-2.0.0';Version='2.0.0';Channel='stable';Artifacts=@($artifact)}
        $manifest=[pscustomobject]@{
            Source=[pscustomobject]@{canonicalUri='https://official.example.test/'}
            artifact=[pscustomobject]@{
                formats=@('exe');architectures=@('x64','neutral');allowUnknownArchitecture=$false
                acquisitionPolicy=[pscustomobject]@{mode='officialHttpsSourceAllowed';trustedRedirectHosts=@()}
            }
        }
        $result=InModuleScope Wintainium.Core -Parameters @{Release=$release;Manifest=$manifest;MachineArchitecture='x64'} {
            param($Release,$Manifest,$MachineArchitecture)
            Select-WintainiumArtifact -Release $Release -Manifest $Manifest -MachineArchitecture $MachineArchitecture
        }
        $result.SelectedArtifact | Should -BeNullOrEmpty
        $result.Observations[0].ArchitectureInspectionCandidate | Should -BeFalse
    }

    It 'does not admit source-only inspection when the declared source and canonical source disagree' {
        $artifact=[pscustomobject]@{
            Uri='https://download.example.test/setup.exe'
            SourcePageUri='https://unrelated.example.org/download'
            Format='exe'
            Architecture='unknown'
            FileName='setup.exe'
        }
        $release=[pscustomobject]@{ReleaseId='release-2.0.0';Version='2.0.0';Channel='stable';Artifacts=@($artifact)}
        $manifest=[pscustomobject]@{
            Source=[pscustomobject]@{canonicalUri='https://official.example.test/'}
            artifact=[pscustomobject]@{
                formats=@('exe');architectures=@('x64','neutral');allowUnknownArchitecture=$false
                acquisitionPolicy=[pscustomobject]@{mode='officialHttpsSourceAllowed';trustedRedirectHosts=@()}
            }
        }
        $result=InModuleScope Wintainium.Core -Parameters @{Release=$release;Manifest=$manifest;MachineArchitecture='x64'} {
            param($Release,$Manifest,$MachineArchitecture)
            Select-WintainiumArtifact -Release $Release -Manifest $Manifest -MachineArchitecture $MachineArchitecture
        }
        $result.SelectedArtifact | Should -BeNullOrEmpty
        $result.Observations[0].ArchitectureInspectionCandidate | Should -BeFalse
    }

    It 'does not treat MD5 as publisher SHA256 evidence for unknown-architecture inspection' {
        $artifact=[pscustomobject]@{Uri='https://example.test/setup.exe';Format='exe';Architecture='unknown';Hashes=@([pscustomobject]@{Algorithm='MD5';Value=('A'*32)})}
        $release=[pscustomobject]@{ReleaseId='release-2.0.0';Version='2.0.0';Channel='stable';Artifacts=@($artifact)}
        $manifest=[pscustomobject]@{artifact=[pscustomobject]@{formats=@('exe');architectures=@('x64','neutral');allowUnknownArchitecture=$false}}
        $result=InModuleScope Wintainium.Core -Parameters @{Release=$release;Manifest=$manifest;MachineArchitecture='x64'} {
            param($Release,$Manifest,$MachineArchitecture)
            Select-WintainiumArtifact -Release $Release -Manifest $Manifest -MachineArchitecture $MachineArchitecture
        }
        $result.SelectedArtifact | Should -BeNullOrEmpty
        $result.Observations[0].ArchitectureInspectionCandidate | Should -BeFalse
    }

    It 'recognizes dictionary SHA256 metadata for unknown-architecture static inspection' {
        $artifact=[pscustomobject]@{Uri='https://example.test/setup.exe';Format='exe';Architecture='unknown';Hashes=@{SHA256=('A'*64)}}
        $release=[pscustomobject]@{ReleaseId='release-2.0.0';Version='2.0.0';Channel='stable';Artifacts=@($artifact)}
        $manifest=[pscustomobject]@{artifact=[pscustomobject]@{formats=@('exe');architectures=@('x64','neutral');allowUnknownArchitecture=$false}}
        $result=InModuleScope Wintainium.Core -Parameters @{Release=$release;Manifest=$manifest;MachineArchitecture='x64'} {
            param($Release,$Manifest,$MachineArchitecture)
            Select-WintainiumArtifact -Release $Release -Manifest $Manifest -MachineArchitecture $MachineArchitecture
        }
        $result.SelectedArtifact | Should -Not -BeNullOrEmpty
        $result.SelectedArtifact.ArchitectureInspectionRequired | Should -BeTrue
        $result.SelectedArtifact.ArchitectureInspectionAssurance | Should -Be 'PublisherChecksumEvidence'
    }

}

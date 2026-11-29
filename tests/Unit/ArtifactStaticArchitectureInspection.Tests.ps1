$testRoot = Split-Path -Parent $PSScriptRoot
$modulePath = Join-Path (Split-Path -Parent $testRoot) 'core/Wintainium.Core/Wintainium.Core.psd1'
Import-Module $modulePath -Force

BeforeAll {
    Add-Type -AssemblyName System.IO.Compression
    Add-Type -AssemblyName System.IO.Compression.FileSystem

    function New-TestStaticPeBytes {
        param([ValidateSet('x86','x64','arm64')][string]$Architecture)
        $bytes=[byte[]]::new(512)
        $bytes[0]=0x4D; $bytes[1]=0x5A
        [BitConverter]::GetBytes([int]0x80).CopyTo($bytes,0x3C)
        [BitConverter]::GetBytes([uint32]0x00004550).CopyTo($bytes,0x80)
        $machine=switch($Architecture){'x86'{[uint16]0x014C};'x64'{[uint16]0x8664};'arm64'{[uint16]0xAA64}}
        [BitConverter]::GetBytes($machine).CopyTo($bytes,0x84)
        return ,$bytes
    }

    function New-TestStaticZip {
        param([Parameter(Mandatory)][string]$Path,[Parameter(Mandatory)][string[]]$Architectures)
        $archive=[System.IO.Compression.ZipFile]::Open($Path,[System.IO.Compression.ZipArchiveMode]::Create)
        try {
            $i=0
            foreach($architecture in $Architectures) {
                $entry=$archive.CreateEntry("bin/payload-$i.exe")
                $stream=$entry.Open()
                try {
                    $bytes=New-TestStaticPeBytes -Architecture $architecture
                    $stream.Write($bytes,0,$bytes.Length)
                } finally { $stream.Dispose() }
                $i++
            }
        } finally { $archive.Dispose() }
    }
}

Describe 'Static artifact architecture inspection' {
    It 'maps supported MSI template architecture tokens and keeps IA64 unsupported' {
        foreach ($case in @(
            [pscustomobject]@{Template='Intel;1033';Expected='x86'},
            [pscustomobject]@{Template='x64;1033';Expected='x64'},
            [pscustomobject]@{Template='Arm64;1033';Expected='arm64'},
            [pscustomobject]@{Template='Intel64;1033';Expected='ia64'},
            [pscustomobject]@{Template='';Expected='unknown'}
        )) {
            $result=InModuleScope Wintainium.Core -Parameters @{Template=$case.Template} {
                param($Template) Resolve-WintainiumMsiTemplateArchitecture -Template $Template
            }
            $result | Should -Be $case.Expected
        }
    }
    It 'reports direct EXE outer architecture without promoting it to installed payload architecture' {
        $path=Join-Path $TestDrive 'setup.exe'
        [System.IO.File]::WriteAllBytes($path,(New-TestStaticPeBytes -Architecture x64))
        $result=InModuleScope Wintainium.Core -Parameters @{Path=$path} {
            param($Path) Inspect-WintainiumArtifactStaticArchitecture -Path $Path -Format exe
        }
        $result.Status | Should -Be 'Unresolved'
        $result.OuterArchitecture | Should -Be 'x64'
        $result.ResolvedArchitecture | Should -BeNullOrEmpty
        $result.SHA256 | Should -Match '^[A-F0-9]{64}$'
        $result.Authenticode | Should -Not -BeNullOrEmpty
    }

    It 'resolves ZIP payload architecture when all inspected PE files agree' {
        $path=Join-Path $TestDrive 'payload-x64.zip'
        New-TestStaticZip -Path $path -Architectures @('x64','x64')
        $result=InModuleScope Wintainium.Core -Parameters @{Path=$path} {
            param($Path) Inspect-WintainiumArtifactStaticArchitecture -Path $Path -Format zip
        }
        $result.Status | Should -Be 'Resolved'
        $result.ReasonCode | Should -Be 'ZipPayloadArchitectureResolved'
        $result.PayloadArchitectures | Should -Contain 'x64'
        $result.ResolvedArchitecture | Should -Be 'x64'
    }

    It 'leaves ZIP payload architecture unresolved when contained PE architectures conflict' {
        $path=Join-Path $TestDrive 'mixed.zip'
        New-TestStaticZip -Path $path -Architectures @('x86','x64')
        $result=InModuleScope Wintainium.Core -Parameters @{Path=$path} {
            param($Path) Inspect-WintainiumArtifactStaticArchitecture -Path $Path -Format zip
        }
        $result.Status | Should -Be 'Unresolved'
        $result.ReasonCode | Should -Be 'MixedPayloadArchitectures'
        $result.PayloadArchitectures | Should -Contain 'x86'
        $result.PayloadArchitectures | Should -Contain 'x64'
        $result.ResolvedArchitecture | Should -BeNullOrEmpty
    }

    It 'rejects malformed ZIP static inspection without guessing architecture' {
        $path=Join-Path $TestDrive 'broken.zip'
        [System.IO.File]::WriteAllText($path,'not a zip')
        $result=InModuleScope Wintainium.Core -Parameters @{Path=$path} {
            param($Path) Inspect-WintainiumArtifactStaticArchitecture -Path $Path -Format zip
        }
        $result.Status | Should -Be 'Unresolved'
        $result.ReasonCode | Should -Be 'StaticInspectionFailed'
        $result.ResolvedArchitecture | Should -BeNullOrEmpty
    }

    It 'resolves MSI package architecture from static summary evidence' {
        $path=Join-Path $TestDrive 'package.msi'
        [System.IO.File]::WriteAllText($path,'static MSI test fixture')
        $result=InModuleScope Wintainium.Core -Parameters @{Path=$path} {
            param($Path)
            Mock Get-WintainiumMsiStaticArchitecture {
                [pscustomobject]@{Status='Resolved';Architecture='x64';Template='x64;1033';Inspector='msi-summary';Reason='MSI template architecture fixture.'}
            }
            Inspect-WintainiumArtifactStaticArchitecture -Path $Path -Format msi
        }
        $result.Status | Should -Be 'Resolved'
        $result.ReasonCode | Should -Be 'MsiPackageArchitectureResolved'
        $result.PayloadArchitectures | Should -Contain 'x64'
        $result.ResolvedArchitecture | Should -Be 'x64'
    }

    It 'integrates ZIP static inspection only after supported checksum verification' {
        $path=Join-Path $TestDrive 'payload-arm64.zip'
        New-TestStaticZip -Path $path -Architectures @('arm64')
        $download=[pscustomobject]@{Status='Downloaded';DestinationPath=$path}
        $artifact=[pscustomobject]@{Format='zip';FileName='payload.zip'}
        $verification=[pscustomobject]@{Status='Verified';Algorithm='SHA256'}
        $result=InModuleScope Wintainium.Core -Parameters @{Download=$download;Artifact=$artifact;Verification=$verification} {
            param($Download,$Artifact,$Verification)
            Resolve-WintainiumInstallerPayloadArchitecture -DownloadResult $Download -SelectedArtifact $Artifact -VerificationResult $Verification -MachineArchitecture x64
        }
        $result.Status | Should -Be 'Resolved'
        $result.ResolvedArchitecture | Should -Be 'arm64'
        $result.StaticInspection.SHA256 | Should -Match '^[A-F0-9]{64}$'
    }

    It 'discards architecture evidence when the file no longer matches the verified SHA256' {
        $path=Join-Path $TestDrive 'changed.zip'
        New-TestStaticZip -Path $path -Architectures @('x64')
        $download=[pscustomobject]@{Status='Downloaded';DestinationPath=$path}
        $artifact=[pscustomobject]@{Format='zip';FileName='payload.zip'}
        $verification=[pscustomobject]@{Status='Verified';Algorithm='SHA256';ActualHash=('0'*64)}
        $result=InModuleScope Wintainium.Core -Parameters @{Download=$download;Artifact=$artifact;Verification=$verification} {
            param($Download,$Artifact,$Verification)
            Resolve-WintainiumInstallerPayloadArchitecture -DownloadResult $Download -SelectedArtifact $Artifact -VerificationResult $Verification -MachineArchitecture x64
        }
        $result.Status | Should -Be 'Unresolved'
        $result.ReasonCode | Should -Be 'ArtifactChangedAfterVerification'
        $result.ResolvedArchitecture | Should -BeNullOrEmpty
    }

    It 'accepts pinned Authenticode verification and binds inspection to its file SHA256' {
        $path=Join-Path $TestDrive 'authenticode-bound.zip'
        New-TestStaticZip -Path $path -Architectures @('x64')
        $fileHash=(Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash
        $download=[pscustomobject]@{Status='Downloaded';DestinationPath=$path}
        $artifact=[pscustomobject]@{Format='zip';FileName='payload.zip'}
        $verification=[pscustomobject]@{
            Status='VerifiedWithAuthenticode'
            IsSuccessful=$true
            Algorithm='Authenticode'
            FileSHA256=$fileHash
            SignerThumbprint='E5F90D30C99E27898EC4DB985AAC96130AAB93AE'
        }
        $result=InModuleScope Wintainium.Core -Parameters @{Download=$download;Artifact=$artifact;Verification=$verification} {
            param($Download,$Artifact,$Verification)
            Resolve-WintainiumInstallerPayloadArchitecture -DownloadResult $Download -SelectedArtifact $Artifact -VerificationResult $Verification -MachineArchitecture x64
        }
        $result.Status | Should -Be 'Resolved'
        $result.ResolvedArchitecture | Should -Be 'x64'
        $result.StaticInspection.SHA256 | Should -Be $fileHash.ToUpperInvariant()
    }

    It 'discards Authenticode inspection evidence when the file SHA256 changes after verification' {
        $path=Join-Path $TestDrive 'authenticode-changed.zip'
        New-TestStaticZip -Path $path -Architectures @('x64')
        $download=[pscustomobject]@{Status='Downloaded';DestinationPath=$path}
        $artifact=[pscustomobject]@{Format='zip';FileName='payload.zip'}
        $verification=[pscustomobject]@{
            Status='VerifiedWithAuthenticode'
            IsSuccessful=$true
            Algorithm='Authenticode'
            FileSHA256=('0'*64)
        }
        $result=InModuleScope Wintainium.Core -Parameters @{Download=$download;Artifact=$artifact;Verification=$verification} {
            param($Download,$Artifact,$Verification)
            Resolve-WintainiumInstallerPayloadArchitecture -DownloadResult $Download -SelectedArtifact $Artifact -VerificationResult $Verification -MachineArchitecture x64
        }
        $result.Status | Should -Be 'Unresolved'
        $result.ReasonCode | Should -Be 'ArtifactChangedAfterVerification'
        $result.ResolvedArchitecture | Should -BeNullOrEmpty
    }

    It 'does not inspect or resolve architecture when checksum verification failed' {
        $path=Join-Path $TestDrive 'payload.zip'
        New-TestStaticZip -Path $path -Architectures @('x64')
        $download=[pscustomobject]@{Status='Downloaded';DestinationPath=$path}
        $artifact=[pscustomobject]@{Format='zip';FileName='payload.zip'}
        $verification=[pscustomobject]@{Status='Failed';Algorithm='SHA256'}
        $result=InModuleScope Wintainium.Core -Parameters @{Download=$download;Artifact=$artifact;Verification=$verification} {
            param($Download,$Artifact,$Verification)
            Resolve-WintainiumInstallerPayloadArchitecture -DownloadResult $Download -SelectedArtifact $Artifact -VerificationResult $Verification -MachineArchitecture x64
        }
        $result.ReasonCode | Should -Be 'VerifiedArtifactRequired'
        $result.StaticInspection | Should -BeNullOrEmpty
    }
}

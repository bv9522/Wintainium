$testRoot = Split-Path -Parent $PSScriptRoot
$modulePath = Join-Path (Split-Path -Parent $testRoot) 'core/Wintainium.Core/Wintainium.Core.psd1'
Import-Module $modulePath -Force

Describe 'Wintainium application install decision' {
    It 'selects the highest deterministic installable release when the application is not installed' {
        InModuleScope Wintainium.Core {
            $manifest = [pscustomobject]@{
                Id='example.app'
                Release=[pscustomobject]@{ channel='stable' }
                Artifact=[pscustomobject]@{ formats=@('exe'); architectures=@('x64'); allowUnknownArchitecture=$false }
            }
            $state = [pscustomobject]@{ ApplicationId='example.app'; InstallationState='NotInstalled' }
            $provider = [pscustomobject]@{
                IsSuccessful=$true
                Releases=@(
                    [pscustomobject]@{ ReleaseId='r1'; Version='1.0.0'; Channel='stable'; Deprecated=$false; Artifacts=@([pscustomobject]@{Uri='https://example.test/one.exe';Format='exe';Architecture='x64'}) },
                    [pscustomobject]@{ ReleaseId='r2'; Version='2.0.0'; Channel='stable'; Deprecated=$false; Artifacts=@([pscustomobject]@{Uri='https://example.test/two.exe';Format='exe';Architecture='x64'}) }
                )
            }

            Mock Get-WintainiumEnvironment { [pscustomobject]@{ MachineArchitecture='x64' } }

            $result = Get-WintainiumApplicationInstallDecision -Manifest $manifest -InstalledState $state -ProviderResult $provider -MachineArchitecture x64

            $result.Status | Should -Be 'InstallAvailable'
            $result.IsInstallAvailable | Should -BeTrue
            $result.SelectedRelease.ReleaseId | Should -Be 'r2'
            $result.SelectedArtifact.Uri | Should -Be 'https://example.test/two.exe'
            $result.IsDeterministic | Should -BeTrue
        }
    }

    It 'does not offer installation for an already installed application' {
        InModuleScope Wintainium.Core {
            $manifest = [pscustomobject]@{ Id='example.app'; Release=[pscustomobject]@{channel='stable'} }
            $state = [pscustomobject]@{ ApplicationId='example.app'; InstallationState='Installed'; Version='1.0.0' }
            $provider = [pscustomobject]@{ IsSuccessful=$true; Releases=@() }

            $result = Get-WintainiumApplicationInstallDecision -Manifest $manifest -InstalledState $state -ProviderResult $provider -MachineArchitecture x64

            $result.Status | Should -Be 'ApplicationAlreadyInstalled'
            $result.IsInstallAvailable | Should -BeFalse
        }
    }

    It 'does not guess when installed state is unknown' {
        InModuleScope Wintainium.Core {
            $manifest = [pscustomobject]@{ Id='example.app'; Release=[pscustomobject]@{channel='stable'} }
            $state = [pscustomobject]@{ ApplicationId='example.app'; InstallationState='Unknown' }
            $provider = [pscustomobject]@{ IsSuccessful=$true; Releases=@() }

            $result = Get-WintainiumApplicationInstallDecision -Manifest $manifest -InstalledState $state -ProviderResult $provider -MachineArchitecture x64

            $result.Status | Should -Be 'DecisionIndeterminate'
            $result.ReasonCode | Should -Be 'InstalledStateUnknown'
            $result.IsDeterministic | Should -BeFalse
        }
    }
}


Describe 'Wintainium release-first artifact selection' {
    It 'prefers a newer MSI release over an older EXE release' {
        InModuleScope Wintainium.Core {
            $manifest = [pscustomobject]@{
                Id='audacity.app'
                Release=[pscustomobject]@{ channel='stable' }
                Artifact=[pscustomobject]@{ formats=@('exe','msi','msix','zip'); architectures=@('x64'); allowUnknownArchitecture=$false }
            }
            $state = [pscustomobject]@{ ApplicationId='audacity.app'; InstallationState='NotInstalled' }
            $provider = [pscustomobject]@{
                IsSuccessful=$true
                Releases=@(
                    [pscustomobject]@{ ReleaseId='old-exe'; Version='3.3.3'; Channel='stable'; Deprecated=$false; Artifacts=@([pscustomobject]@{Uri='https://example.test/audacity-3.3.3.exe';Format='exe';Architecture='x64'}) },
                    [pscustomobject]@{ ReleaseId='new-msi'; Version='4.0.1'; Channel='stable'; Deprecated=$false; Artifacts=@([pscustomobject]@{Uri='https://example.test/audacity-4.0.1.msi';Format='msi';Architecture='x64'}) }
                )
            }

            Mock Get-WintainiumEnvironment { [pscustomobject]@{ MachineArchitecture='x64' } }

            $result = Get-WintainiumApplicationInstallDecision -Manifest $manifest -InstalledState $state -ProviderResult $provider -MachineArchitecture x64

            $result.Status | Should -Be 'InstallAvailable'
            $result.SelectedRelease.ReleaseId | Should -Be 'new-msi'
            $result.SelectedRelease.Version | Should -Be '4.0.1'
            $result.SelectedArtifact.Format | Should -Be 'msi'
        }
    }

    It 'prefers a newer EXE release over an older MSI release' {
        InModuleScope Wintainium.Core {
            $manifest = [pscustomobject]@{
                Id='example.app'
                Release=[pscustomobject]@{ channel='stable' }
                Artifact=[pscustomobject]@{ formats=@('exe','msi','msix','zip'); architectures=@('x64'); allowUnknownArchitecture=$false }
            }
            $state = [pscustomobject]@{ ApplicationId='example.app'; InstallationState='NotInstalled' }
            $provider = [pscustomobject]@{
                IsSuccessful=$true
                Releases=@(
                    [pscustomobject]@{ ReleaseId='old-msi'; Version='1.0.0'; Channel='stable'; Deprecated=$false; Artifacts=@([pscustomobject]@{Uri='https://example.test/app-1.0.0.msi';Format='msi';Architecture='x64'}) },
                    [pscustomobject]@{ ReleaseId='new-exe'; Version='2.0.0'; Channel='stable'; Deprecated=$false; Artifacts=@([pscustomobject]@{Uri='https://example.test/app-2.0.0.exe';Format='exe';Architecture='x64'}) }
                )
            }

            Mock Get-WintainiumEnvironment { [pscustomobject]@{ MachineArchitecture='x64' } }

            $result = Get-WintainiumApplicationInstallDecision -Manifest $manifest -InstalledState $state -ProviderResult $provider -MachineArchitecture x64

            $result.SelectedRelease.ReleaseId | Should -Be 'new-exe'
            $result.SelectedArtifact.Format | Should -Be 'exe'
        }
    }

    It 'uses EXE before MSI when both formats belong to the same release version' {
        InModuleScope Wintainium.Core {
            $manifest = [pscustomobject]@{
                Id='example.app'
                Release=[pscustomobject]@{ channel='stable' }
                Artifact=[pscustomobject]@{ formats=@('exe','msi','msix','zip'); architectures=@('x64'); allowUnknownArchitecture=$false }
            }
            $state = [pscustomobject]@{ ApplicationId='example.app'; InstallationState='NotInstalled' }
            $provider = [pscustomobject]@{
                IsSuccessful=$true
                Releases=@(
                    [pscustomobject]@{
                        ReleaseId='same-release'
                        Version='2.0.0'
                        Channel='stable'
                        Deprecated=$false
                        Artifacts=@(
                            [pscustomobject]@{Uri='https://example.test/app-2.0.0.msi';Format='msi';Architecture='x64'}
                            [pscustomobject]@{Uri='https://example.test/app-2.0.0.exe';Format='exe';Architecture='x64'}
                        )
                    }
                )
            }

            Mock Get-WintainiumEnvironment { [pscustomobject]@{ MachineArchitecture='x64' } }

            $result = Get-WintainiumApplicationInstallDecision -Manifest $manifest -InstalledState $state -ProviderResult $provider -MachineArchitecture x64

            $result.SelectedRelease.ReleaseId | Should -Be 'same-release'
            $result.SelectedArtifact.Format | Should -Be 'exe'
        }
    }}


Describe 'Wintainium initial install release and artifact selection' {
    It 'filters disallowed channels and deprecated releases before selecting the highest stable release' {
        InModuleScope Wintainium.Core {
            $manifest = [pscustomobject]@{
                Id='example.app'
                Release=[pscustomobject]@{ channel='stable' }
                Artifact=[pscustomobject]@{ formats=@('exe'); architectures=@('x64'); allowUnknownArchitecture=$false }
            }
            $state = [pscustomobject]@{ ApplicationId='example.app'; InstallationState='NotInstalled' }
            $provider = [pscustomobject]@{
                IsSuccessful=$true
                Releases=@(
                    [pscustomobject]@{ ReleaseId='stable-old'; Version='1.0.0'; Channel='stable'; Deprecated=$false; Artifacts=@([pscustomobject]@{Uri='https://example.test/old.exe';Format='exe';Architecture='x64'}) },
                    [pscustomobject]@{ ReleaseId='stable-new'; Version='2.0.0'; Channel='stable'; Deprecated=$false; Artifacts=@([pscustomobject]@{Uri='https://example.test/new.exe';Format='exe';Architecture='x64'}) },
                    [pscustomobject]@{ ReleaseId='stable-deprecated'; Version='3.0.0'; Channel='stable'; Deprecated=$true; Artifacts=@([pscustomobject]@{Uri='https://example.test/deprecated.exe';Format='exe';Architecture='x64'}) },
                    [pscustomobject]@{ ReleaseId='pre-release'; Version='4.0.0'; Channel='prerelease'; Deprecated=$false; Artifacts=@([pscustomobject]@{Uri='https://example.test/pre.exe';Format='exe';Architecture='x64'}) }
                )
            }

            Mock Get-WintainiumEnvironment { [pscustomobject]@{ MachineArchitecture='x64' } }

            $result = Get-WintainiumApplicationInstallDecision -Manifest $manifest -InstalledState $state -ProviderResult $provider -MachineArchitecture x64

            $result.Status | Should -Be 'InstallAvailable'
            $result.SelectedRelease.ReleaseId | Should -Be 'stable-new'
            @($result.ReleaseEligibility.EligibleReleases).Count | Should -Be 2
            ($result.ReleaseEligibility.Observations | Where-Object { $_.Release.ReleaseId -eq 'stable-deprecated' }).ReasonCode | Should -Be 'DeprecatedRelease'
            ($result.ReleaseEligibility.Observations | Where-Object { $_.Release.ReleaseId -eq 'pre-release' }).ReasonCode | Should -Be 'ChannelNotPermitted'
        }
    }

    It 'allows prerelease releases when the manifest channel policy is any' {
        InModuleScope Wintainium.Core {
            $manifest = [pscustomobject]@{
                Id='example.app'
                Release=[pscustomobject]@{ channel='any' }
                Artifact=[pscustomobject]@{ formats=@('exe'); architectures=@('x64'); allowUnknownArchitecture=$false }
            }
            $state = [pscustomobject]@{ ApplicationId='example.app'; InstallationState='NotInstalled' }
            $provider = [pscustomobject]@{
                IsSuccessful=$true
                Releases=@(
                    [pscustomobject]@{ ReleaseId='stable'; Version='2.0.0'; Channel='stable'; Deprecated=$false; Artifacts=@([pscustomobject]@{Uri='https://example.test/stable.exe';Format='exe';Architecture='x64'}) },
                    [pscustomobject]@{ ReleaseId='preview'; Version='2.1.0'; Channel='prerelease'; Deprecated=$false; Artifacts=@([pscustomobject]@{Uri='https://example.test/preview.exe';Format='exe';Architecture='x64'}) }
                )
            }

            Mock Get-WintainiumEnvironment { [pscustomobject]@{ MachineArchitecture='x64' } }

            $result = Get-WintainiumApplicationInstallDecision -Manifest $manifest -InstalledState $state -ProviderResult $provider -MachineArchitecture x64

            $result.Status | Should -Be 'InstallAvailable'
            $result.SelectedRelease.ReleaseId | Should -Be 'preview'
            $result.TargetResolution.IsDeterministic | Should -BeTrue
        }
    }

    It 'distinguishes a successful empty release discovery from artifact rejection' {
        InModuleScope Wintainium.Core {
            $manifest = [pscustomobject]@{
                Id='example.app'
                Release=[pscustomobject]@{ channel='stable' }
                Artifact=[pscustomobject]@{ formats=@('exe'); architectures=@('x64'); allowUnknownArchitecture=$false }
            }
            $state = [pscustomobject]@{ ApplicationId='example.app'; InstallationState='NotInstalled' }
            $provider = [pscustomobject]@{
                IsSuccessful=$true
                Status='NoReleasesFound'
                Releases=@()
            }

            Mock Get-WintainiumEnvironment { [pscustomobject]@{ MachineArchitecture='x64' } }

            $result = Get-WintainiumApplicationInstallDecision -Manifest $manifest -InstalledState $state -ProviderResult $provider -MachineArchitecture x64

            $result.Status | Should -Be 'NoInstallableRelease'
            $result.ReasonCode | Should -Be 'NoReleasesFound'
            $result.Reason | Should -Match 'Release discovery returned no releases'
            @($result.ReleaseEligibility.Observations).Count | Should -Be 0
        }
    }

    It 'returns no installable release when every release lacks a selectable artifact' {
        InModuleScope Wintainium.Core {
            $manifest = [pscustomobject]@{
                Id='example.app'
                Release=[pscustomobject]@{ channel='stable' }
                Artifact=[pscustomobject]@{ formats=@('exe'); architectures=@('x64'); allowUnknownArchitecture=$false }
            }
            $state = [pscustomobject]@{ ApplicationId='example.app'; InstallationState='NotInstalled' }
            $provider = [pscustomobject]@{
                IsSuccessful=$true
                Releases=@(
                    [pscustomobject]@{ ReleaseId='wrong-format'; Version='2.0.0'; Channel='stable'; Deprecated=$false; Artifacts=@([pscustomobject]@{Uri='https://example.test/app.msi';Format='msi';Architecture='x64'}) },
                    [pscustomobject]@{ ReleaseId='wrong-architecture'; Version='3.0.0'; Channel='stable'; Deprecated=$false; Artifacts=@([pscustomobject]@{Uri='https://example.test/app.exe';Format='exe';Architecture='arm64'}) }
                )
            }

            Mock Get-WintainiumEnvironment { [pscustomobject]@{ MachineArchitecture='x64' } }

            $result = Get-WintainiumApplicationInstallDecision -Manifest $manifest -InstalledState $state -ProviderResult $provider -MachineArchitecture x64

            $result.Status | Should -Be 'NoInstallableRelease'
            $result.ReasonCode | Should -Be 'NoSelectableArtifact'
            $result.IsInstallAvailable | Should -BeFalse
            @($result.ReleaseEligibility.EligibleReleases).Count | Should -Be 0
            ($result.ReleaseEligibility.Observations | Where-Object { $_.Release.ReleaseId -eq 'wrong-format' }).ReasonCode | Should -Be 'NoSelectableArtifact'
            ($result.ReleaseEligibility.Observations | Where-Object { $_.Release.ReleaseId -eq 'wrong-architecture' }).ReasonCode | Should -Be 'NoSelectableArtifact'
        }
    }

    It 'does not guess when selectable release versions cannot be ranked' {
        InModuleScope Wintainium.Core {
            $manifest = [pscustomobject]@{
                Id='example.app'
                Release=[pscustomobject]@{ channel='stable' }
                Artifact=[pscustomobject]@{ formats=@('exe'); architectures=@('x64'); allowUnknownArchitecture=$false }
            }
            $state = [pscustomobject]@{ ApplicationId='example.app'; InstallationState='NotInstalled' }
            $provider = [pscustomobject]@{
                IsSuccessful=$true
                Releases=@(
                    [pscustomobject]@{ ReleaseId='opaque'; Version='latest'; Channel='stable'; Deprecated=$false; Artifacts=@([pscustomobject]@{Uri='https://example.test/latest.exe';Format='exe';Architecture='x64'}) },
                    [pscustomobject]@{ ReleaseId='semantic'; Version='2.0.0'; Channel='stable'; Deprecated=$false; Artifacts=@([pscustomobject]@{Uri='https://example.test/2.exe';Format='exe';Architecture='x64'}) }
                )
            }

            Mock Get-WintainiumEnvironment { [pscustomobject]@{ MachineArchitecture='x64' } }

            $result = Get-WintainiumApplicationInstallDecision -Manifest $manifest -InstalledState $state -ProviderResult $provider -MachineArchitecture x64

            $result.Status | Should -Be 'DecisionIndeterminate'
            $result.ReasonCode | Should -Be 'VersionRankingUnknown'
            $result.IsInstallAvailable | Should -BeFalse
            $result.IsDeterministic | Should -BeFalse
            $result.SelectedRelease | Should -BeNullOrEmpty
            $result.SelectedArtifact | Should -BeNullOrEmpty
        }
    }

    It 'returns an indeterminate decision for an invalid release channel policy' {
        InModuleScope Wintainium.Core {
            $manifest = [pscustomobject]@{
                Id='example.app'
                Release=[pscustomobject]@{ channel='nightly' }
                Artifact=[pscustomobject]@{ formats=@('exe'); architectures=@('x64'); allowUnknownArchitecture=$false }
            }
            $state = [pscustomobject]@{ ApplicationId='example.app'; InstallationState='NotInstalled' }
            $provider = [pscustomobject]@{ IsSuccessful=$true; Releases=@() }

            $result = Get-WintainiumApplicationInstallDecision -Manifest $manifest -InstalledState $state -ProviderResult $provider -MachineArchitecture x64

            $result.Status | Should -Be 'DecisionIndeterminate'
            $result.ReasonCode | Should -Be 'InvalidReleasePolicy'
            $result.IsDeterministic | Should -BeFalse
        }
    }

    It 'does not offer installation when provider discovery is unsuccessful' {
        InModuleScope Wintainium.Core {
            $manifest = [pscustomobject]@{
                Id='example.app'
                Release=[pscustomobject]@{ channel='stable' }
                Artifact=[pscustomobject]@{ formats=@('exe'); architectures=@('x64'); allowUnknownArchitecture=$false }
            }
            $state = [pscustomobject]@{ ApplicationId='example.app'; InstallationState='NotInstalled' }
            $provider = [pscustomobject]@{ IsSuccessful=$false; Releases=@(); Errors=@([pscustomobject]@{Code='ProviderFailed'}) }

            $result = Get-WintainiumApplicationInstallDecision -Manifest $manifest -InstalledState $state -ProviderResult $provider -MachineArchitecture x64

            $result.Status | Should -Be 'ProviderDiscoveryUnsuccessful'
            $result.ReasonCode | Should -Be 'ProviderDiscoveryUnsuccessful'
            $result.IsInstallAvailable | Should -BeFalse
            $result.IsDeterministic | Should -BeFalse
        }
    }


}

Describe 'Wintainium public application install command' {
    It 'is exported from the Core module' {
        (Get-Command Invoke-WintainiumApplicationInstall -Module Wintainium.Core).CommandType | Should -Be 'Function'
    }

    It 'invokes the shared lifecycle in Install mode and preserves the public result projection' {
        InModuleScope Wintainium.Core {
            $lifecycle = [pscustomobject]@{
                OperationId='install-operation'
                IsSuccessful=$true
                WasCancelled=$false
                StageResults=@()
                Error=$null
            }
            $public = [pscustomobject]@{
                OperationId='install-operation'
                IsSuccessful=$true
                WasCancelled=$false
                Status='Completed'
                ApplicationId='example.app'
                Stages=@()
                Errors=@()
                Warnings=@()
                LogEvents=@()
                Error=$null
            }

            Mock Invoke-WintainiumApplicationLifecycle { $lifecycle }
            Mock ConvertTo-WintainiumPublicApplicationLifecycleResult { $public }

            $result = Invoke-WintainiumApplicationInstall -ManifestPath 'C:example.wintainium.json' -StateRoot 'C:state' -MachineArchitecture x64 -DownloadRoot 'C:downloads'

            $result.OperationId | Should -Be 'install-operation'
            $result.Status | Should -Be 'Completed'
            Should -Invoke Invoke-WintainiumApplicationLifecycle -Times 1 -Exactly -ParameterFilter {
                $OperationKind -eq 'Install' -and
                $ManifestPath -eq 'C:example.wintainium.json' -and
                $StateRoot -eq 'C:state' -and
                $MachineArchitecture -eq 'x64' -and
                $DownloadRoot -eq 'C:downloads'
            }
            Should -Invoke ConvertTo-WintainiumPublicApplicationLifecycleResult -Times 1 -Exactly
        }
    }
}



Describe 'Wintainium install failure troubleshooting diagnostics' {
    It 'projects a failure-only breadcrumb across discovery, decision, download, and verification' {
        InModuleScope Wintainium.Core {
            $lifecycle = [pscustomobject]@{
                OperationId='install-diagnostic-operation'
                IsSuccessful=$false
                WasCancelled=$false
                StageResults=@(
                    [pscustomobject]@{
                        StageName='ReleaseDiscovery'
                        Execution=[pscustomobject]@{
                            Result=[pscustomobject]@{
                                IsSuccessful=$true
                                ProviderId='Wintainium.provider.example'
                                Releases=@([pscustomobject]@{ReleaseId='release-1';Version='4.0.1'})
                            }
                        }
                    }
                    [pscustomobject]@{
                        StageName='UpdateDecision'
                        Execution=[pscustomobject]@{
                            Result=[pscustomobject]@{
                                IsSuccessful=$true
                                Status='InstallAvailable'
                                SelectedRelease=[pscustomobject]@{Version='4.0.1'}
                                SelectedArtifact=[pscustomobject]@{
                                    FileName='example-4.0.1.msi'
                                    Format='msi'
                                    Architecture='x64'
                                    Hashes=@()
                                }
                            }
                        }
                    }
                    [pscustomobject]@{
                        StageName='Download'
                        Execution=[pscustomobject]@{
                            Result=[pscustomobject]@{
                                IsSuccessful=$true
                                Status='Downloaded'
                                FileName='example-4.0.1.msi'
                                DestinationPath='C:\downloads\example-4.0.1.msi'
                                BytesWritten=12345
                            }
                        }
                    }
                    [pscustomobject]@{
                        StageName='Verification'
                        Execution=[pscustomobject]@{
                            Result=[pscustomobject]@{
                                IsSuccessful=$false
                                Status='Failed'
                                FailureKind='VerificationMetadataMissing'
                                ExpectedHash=$null
                                ActualHash=$null
                            }
                        }
                    }
                )
                Error=[pscustomobject]@{Code='OrchestrationStageExecutionFailed';Message='The selected artifact contains no SHA256 verification evidence.'}
            }

            $result = ConvertTo-WintainiumPublicApplicationLifecycleResult -LifecycleResult $lifecycle

            @($result.TroubleshootingDiagnostics).Count | Should -Be 4
            $result.TroubleshootingDiagnostics[0].Message | Should -Match "provider 'Wintainium.provider.example' reported 1 release"
            $result.TroubleshootingDiagnostics[1].Message | Should -Match "release 4.0.1"
            $result.TroubleshootingDiagnostics[1].Message | Should -Match "artifact 'example-4.0.1.msi'"
            $result.TroubleshootingDiagnostics[1].Message | Should -Match 'verification hashes: 0'
            $result.TroubleshootingDiagnostics[2].Message | Should -Match "file 'example-4.0.1.msi'"
            $result.TroubleshootingDiagnostics[3].Message | Should -Match 'failure VerificationMetadataMissing'
            $result.TroubleshootingDiagnostics[3].Message | Should -Match 'expected SHA256 not available'
        }
    }

    It 'preserves release and artifact rejection reasons when no installable target exists' {
        InModuleScope Wintainium.Core {
            $release = [pscustomobject]@{
                ReleaseId='attribute-changer-1.0'
                Version='1.0'
                Channel='stable'
                Artifacts=@([pscustomobject]@{
                    Uri='https://www.petges.lu/downloads/attribute-changer.zip'
                    FileName='attribute-changer.zip'
                    Format='zip'
                    Architecture='x64'
                })
            }
            $artifactObservation = [pscustomobject]@{
                Artifact=$release.Artifacts[0]
                Eligible=$false
                ReasonCode='FormatNotPermitted'
                Reason='Artifact format zip is not permitted by the manifest.'
                Format='zip'
                Architecture='x64'
            }
            $releaseObservation = [pscustomobject]@{
                Release=$release
                SelectedArtifact=$null
                ArtifactObservations=@($artifactObservation)
                Selectable=$false
                ReasonCode='NoSelectableArtifact'
                Reason='The release has no artifact permitted for the target machine.'
            }
            $lifecycle = [pscustomobject]@{
                OperationId='no-installable-target'
                IsSuccessful=$true
                WasCancelled=$false
                StageResults=@(
                    [pscustomobject]@{
                        StageName='ReleaseDiscovery'
                        Execution=[pscustomobject]@{
                            Result=[pscustomobject]@{
                                IsSuccessful=$true
                                Status='Success'
                                Releases=@($release)
                            }
                        }
                    }
                    [pscustomobject]@{
                        StageName='UpdateDecision'
                        Execution=[pscustomobject]@{
                            Result=[pscustomobject]@{
                                IsSuccessful=$true
                                Status='NoInstallableRelease'
                                ReasonCode='NoSelectableArtifact'
                                Reason='No discovered release has a selectable artifact for this machine.'
                                SelectedArtifact=$null
                                ReleaseEligibility=[pscustomobject]@{
                                    Observations=@($releaseObservation)
                                }
                            }
                        }
                    }
                )
                Error=$null
            }

            $result = ConvertTo-WintainiumPublicApplicationLifecycleResult -LifecycleResult $lifecycle
            $messages = @($result.TroubleshootingDiagnostics | ForEach-Object Message) -join [Environment]::NewLine

            $messages | Should -Match 'NoSelectableArtifact'
            $messages | Should -Match 'attribute-changer.zip'
            $messages | Should -Match 'FormatNotPermitted'
            $messages | Should -Match 'Artifact format zip is not permitted'
        }
    }

    It 'does not expose troubleshooting diagnostics for a successful operation' {
        InModuleScope Wintainium.Core {
            $lifecycle = [pscustomobject]@{
                OperationId='successful-install'
                IsSuccessful=$true
                WasCancelled=$false
                StageResults=@()
                Error=$null
            }

            $result = ConvertTo-WintainiumPublicApplicationLifecycleResult -LifecycleResult $lifecycle

            @($result.TroubleshootingDiagnostics).Count | Should -Be 0
        }
    }
}

Describe 'Wintainium shared lifecycle install execution' {
    It 'uses the existing download, verification, installer, and reconciliation stages for a first install' {
        InModuleScope Wintainium.Core {
            $operationId = [guid]::NewGuid().ToString()
            $manifest = [pscustomobject]@{
                Id='example.app'
                Source=[pscustomobject]@{pluginId='Wintainium.provider.github-releases';requiredContractVersion='1';settings=@{}}
                Installer=[pscustomobject]@{pluginId='installer';requiredContractVersion='1';settings=@{}}
                Reconciliation=[pscustomobject]@{pluginId='reconciliation';requiredContractVersion='1';settings=@{}}
                Release=[pscustomobject]@{channel='stable'}
                Artifact=[pscustomobject]@{formats=@('exe');architectures=@('x64');allowUnknownArchitecture=$false;authenticodePolicy=[pscustomobject]@{trustedSignerThumbprints=@('E5F90D30C99E27898EC4DB985AAC96130AAB93AE')}}
            }
            $provider = [pscustomobject]@{PluginId='Wintainium.provider.github-releases';PluginType='Provider'}
            $installer = [pscustomobject]@{PluginId='installer';PluginType='Installer'}
            $reconciliationPlugin = [pscustomobject]@{PluginId='reconciliation';PluginType='Reconciliation'}
            $release = [pscustomobject]@{OperationId=$operationId;IsSuccessful=$true;Status='DiscoveryCompleted';Releases=@([pscustomobject]@{ReleaseId='r1';Version='1.0.0';Channel='stable';Deprecated=$false;Artifacts=@([pscustomobject]@{Uri='https://example.test/app.exe';Format='exe';Architecture='x64'})});Errors=@();Warnings=@();LogEvents=@()}
            $decision = [pscustomobject]@{OperationId=$operationId;Status='InstallAvailable';IsInstallAvailable=$true;SelectedRelease=$release.Releases[0];SelectedArtifact=$release.Releases[0].Artifacts[0]}
            $download = [pscustomobject]@{OperationId=$operationId;Status='Downloaded';Uri='https://example.test/app.exe';FileName='app.exe';DestinationPath='C:downloadsapp.exe';BytesWritten=10}
            $verification = [pscustomobject]@{OperationId=$operationId;IsSuccessful=$true;Status='VerifiedWithAuthenticode';Algorithm='Authenticode';FileSHA256=('a'*64);SignerThumbprint='E5F90D30C99E27898EC4DB985AAC96130AAB93AE';DestinationPath='C:downloadsapp.exe'}
            $selection = [pscustomobject]@{IsSelected=$true;InstallerPlugin=$installer;ArtifactFormat='exe'}
            $installation = [pscustomobject]@{OperationId=$operationId;Status='Completed';ExitCode=0}
            $reconciliationResult = [pscustomobject]@{OperationId=$operationId;IsSuccessful=$true;Status='Reconciled';Evidence=[pscustomobject]@{ApplicationId='example.app';InstallationState='Installed';Version='1.0.0';VersionSource='Fixture';Architecture='x64';Channel='stable';InstallationLocation='C:Program FilesExample';EvidenceSource='Fixture'};Errors=@();Warnings=@();LogEvents=@()}

            Mock New-WintainiumOrchestrationRequest { [pscustomobject]@{IsValid=$true;Request=[pscustomobject]@{OperationId=$operationId;ManifestPath='C:example.json';MachineArchitecture='x64';DownloadRoot='C:downloads'};Errors=@()} }
            Mock Test-WintainiumApplicationDefinition { [pscustomobject]@{OperationId=$operationId;IsValid=$true;Manifest=$manifest;ProviderPlugin=$provider;InstallerPlugin=$installer;ReconciliationPlugin=$reconciliationPlugin;Errors=@();Warnings=@();LogEvents=@()} }
            Mock Invoke-WintainiumProviderOperation { $release }
            Mock Get-WintainiumInstalledApplicationState { [pscustomobject]@{ApplicationId='example.app';InstallationState='NotInstalled'} }
            Mock Get-WintainiumApplicationInstallDecision { $decision }
            Mock New-WintainiumDownloadRequest { [pscustomobject]@{OperationId=$operationId;SelectedRelease=$decision.SelectedRelease;SelectedArtifact=$decision.SelectedArtifact} }
            Mock Invoke-WintainiumDownload { $download }
            Mock Invoke-WintainiumArtifactVerification { $verification }
            Mock Select-WintainiumInstaller { $selection }
            Mock New-WintainiumInstallerRequest { [pscustomobject]@{IsValid=$true;Request=[pscustomobject]@{OperationId=$operationId;DownloadOperationId=$operationId;Manifest=$manifest;Installer=$manifest.Installer;Artifact=[pscustomobject]@{Path='C:downloadsapp.exe';Uri='https://example.test/app.exe';FileName='app.exe'}};Errors=@()} }
            Mock New-WintainiumInstallerInvocation { [pscustomobject]@{IsValid=$true;Invocation=[pscustomobject]@{OperationId=$operationId;PluginId='installer';ArtifactPath='C:downloadsapp.exe';ArtifactFormat='exe';Settings=@{}};Error=$null} }
            Mock Invoke-WintainiumInstallerOperation { $installation }
            Mock Invoke-WintainiumReconciliationOperation { $reconciliationResult }
            Mock Invoke-WintainiumDownloadArtifactCleanup { [pscustomobject]@{IsSuccessful=$true;Status='Cleaned'} }

            $result = Invoke-WintainiumApplicationLifecycle -ManifestPath 'C:example.json' -StateRoot 'C:state' -MachineArchitecture x64 -DownloadRoot 'C:downloads' -OperationKind Install
            Should -Invoke Invoke-WintainiumProviderOperation -Times 1 -Exactly -ParameterFilter { -not $Request.Settings.ContainsKey('maxPages') }

            $result.IsSuccessful | Should -BeTrue
            $result.State.Status | Should -Be 'Completed'
            @($result.StageResults).Count | Should -Be 8
            $result.StageResults[-1].Execution.Result.Evidence.InstallationState | Should -Be 'Installed'
            Should -Invoke Get-WintainiumApplicationInstallDecision -Times 1 -Exactly
            Should -Invoke Invoke-WintainiumDownload -Times 1 -Exactly
            Should -Invoke Invoke-WintainiumArtifactVerification -Times 1 -Exactly -ParameterFilter { $TrustedAuthenticodeSignerThumbprints -contains 'E5F90D30C99E27898EC4DB985AAC96130AAB93AE' }
            Should -Invoke Select-WintainiumInstaller -Times 1 -Exactly
            Should -Invoke Invoke-WintainiumInstallerOperation -Times 1 -Exactly
            Should -Invoke Invoke-WintainiumReconciliationOperation -Times 1 -Exactly
        }
    }
}

Describe 'Wintainium first-install orchestration boundaries' {
    It 'stops first-install orchestration at verification failure and never invokes the installer or reconciliation' {
        InModuleScope Wintainium.Core {
            $operationId = [guid]::NewGuid().ToString()
            $manifest = [pscustomobject]@{
                Id='example.app'
                Source=[pscustomobject]@{pluginId='provider';requiredContractVersion='1';settings=@{}}
                Installer=[pscustomobject]@{pluginId='installer';requiredContractVersion='1';settings=@{}}
                Reconciliation=[pscustomobject]@{pluginId='reconciliation';requiredContractVersion='1';settings=@{}}
                Release=[pscustomobject]@{channel='stable'}
                Artifact=[pscustomobject]@{formats=@('exe');architectures=@('x64');allowUnknownArchitecture=$false}
            }
            $provider = [pscustomobject]@{PluginId='provider';PluginType='Provider'}
            $installer = [pscustomobject]@{PluginId='installer';PluginType='Installer'}
            $reconciliation = [pscustomobject]@{PluginId='reconciliation';PluginType='Reconciliation'}
            $release = [pscustomobject]@{OperationId=$operationId;IsSuccessful=$true;Status='DiscoveryCompleted';Releases=@([pscustomobject]@{ReleaseId='r1';Version='1.0.0';Channel='stable';Deprecated=$false;Artifacts=@([pscustomobject]@{Uri='https://example.test/app.exe';Format='exe';Architecture='x64'})});Errors=@();Warnings=@();LogEvents=@()}
            $decision = [pscustomobject]@{OperationId=$operationId;Status='InstallAvailable';IsInstallAvailable=$true;SelectedRelease=$release.Releases[0];SelectedArtifact=$release.Releases[0].Artifacts[0]}
            $download = [pscustomobject]@{OperationId=$operationId;IsSuccessful=$true;Status='Downloaded';Uri='https://example.test/app.exe';FileName='app.exe';DestinationPath='C:\downloads\app.exe'}
            $verification = [pscustomobject]@{OperationId=$operationId;IsSuccessful=$false;Status='Failed';FailureKind='HashMismatch';ErrorMessage='The downloaded artifact hash did not match the expected hash.'}

            Mock New-WintainiumOrchestrationRequest { [pscustomobject]@{IsValid=$true;Request=[pscustomobject]@{OperationId=$operationId;ManifestPath='C:\example.json';MachineArchitecture='x64';DownloadRoot='C:\downloads'};Errors=@()} }
            Mock Test-WintainiumApplicationDefinition { [pscustomobject]@{OperationId=$operationId;IsValid=$true;Manifest=$manifest;ProviderPlugin=$provider;InstallerPlugin=$installer;ReconciliationPlugin=$reconciliation;Errors=@();Warnings=@();LogEvents=@()} }
            Mock Invoke-WintainiumProviderOperation { $release }
            Mock Get-WintainiumInstalledApplicationState { [pscustomobject]@{ApplicationId='example.app';InstallationState='NotInstalled'} }
            Mock Get-WintainiumApplicationInstallDecision { $decision }
            Mock New-WintainiumDownloadRequest { [pscustomobject]@{OperationId=$operationId;SelectedRelease=$decision.SelectedRelease;SelectedArtifact=$decision.SelectedArtifact} }
            Mock Invoke-WintainiumDownload { $download }
            Mock Invoke-WintainiumArtifactVerification { $verification }
            Mock Select-WintainiumInstaller { throw 'installer selection must not execute after verification failure' }
            Mock Invoke-WintainiumInstallerOperation { throw 'installer must not execute after verification failure' }
            Mock Invoke-WintainiumReconciliationOperation { throw 'reconciliation must not execute after verification failure' }
            Mock Invoke-WintainiumDownloadArtifactCleanup { [pscustomobject]@{IsSuccessful=$true;Status='Cleaned'} }

            $result = Invoke-WintainiumApplicationLifecycle -ManifestPath 'C:\example.json' -StateRoot 'C:\state' -MachineArchitecture x64 -DownloadRoot 'C:\downloads' -OperationKind Install

            $result.IsSuccessful | Should -BeFalse
            $result.State.Status | Should -Be 'Failed'
            $result.State.FailedStage.Name | Should -Be 'Verification'
            $result.Error.Code | Should -Be 'OrchestrationStageExecutionFailed'
            Should -Invoke Invoke-WintainiumArtifactVerification -Times 1 -Exactly
            Should -Invoke Select-WintainiumInstaller -Times 0 -Exactly
            Should -Invoke Invoke-WintainiumInstallerOperation -Times 0 -Exactly
            Should -Invoke Invoke-WintainiumReconciliationOperation -Times 0 -Exactly
        }
    }

    It 'does not reconcile a first install when the native installer fails' {
        InModuleScope Wintainium.Core {
            $operationId = [guid]::NewGuid().ToString()
            $manifest = [pscustomobject]@{
                Id='example.app'
                Source=[pscustomobject]@{pluginId='provider';requiredContractVersion='1';settings=@{}}
                Installer=[pscustomobject]@{pluginId='installer';requiredContractVersion='1';settings=@{}}
                Reconciliation=[pscustomobject]@{pluginId='reconciliation';requiredContractVersion='1';settings=@{}}
                Release=[pscustomobject]@{channel='stable'}
                Artifact=[pscustomobject]@{formats=@('exe');architectures=@('x64');allowUnknownArchitecture=$false}
            }
            $provider = [pscustomobject]@{PluginId='provider';PluginType='Provider'}
            $installer = [pscustomobject]@{PluginId='installer';PluginType='Installer'}
            $reconciliation = [pscustomobject]@{PluginId='reconciliation';PluginType='Reconciliation'}
            $release = [pscustomobject]@{OperationId=$operationId;IsSuccessful=$true;Status='DiscoveryCompleted';Releases=@([pscustomobject]@{ReleaseId='r1';Version='1.0.0';Channel='stable';Deprecated=$false;Artifacts=@([pscustomobject]@{Uri='https://example.test/app.exe';Format='exe';Architecture='x64'})});Errors=@();Warnings=@();LogEvents=@()}
            $decision = [pscustomobject]@{OperationId=$operationId;Status='InstallAvailable';IsInstallAvailable=$true;SelectedRelease=$release.Releases[0];SelectedArtifact=$release.Releases[0].Artifacts[0]}
            $download = [pscustomobject]@{OperationId=$operationId;IsSuccessful=$true;Status='Downloaded';Uri='https://example.test/app.exe';FileName='app.exe';DestinationPath='C:\downloads\app.exe'}
            $verification = [pscustomobject]@{OperationId=$operationId;IsSuccessful=$true;Status='Verified';Algorithm='SHA256';ExpectedHash=('a'*64);ActualHash=('a'*64)}
            $selection = [pscustomobject]@{IsSelected=$true;InstallerPlugin=$installer;ArtifactFormat='exe'}
            $installation = [pscustomobject]@{OperationId=$operationId;IsSuccessful=$false;Status='Failed';FailureKind='InstallerFailed';ErrorMessage='The installer exited unsuccessfully.'}

            Mock New-WintainiumOrchestrationRequest { [pscustomobject]@{IsValid=$true;Request=[pscustomobject]@{OperationId=$operationId;ManifestPath='C:\example.json';MachineArchitecture='x64';DownloadRoot='C:\downloads'};Errors=@()} }
            Mock Test-WintainiumApplicationDefinition { [pscustomobject]@{OperationId=$operationId;IsValid=$true;Manifest=$manifest;ProviderPlugin=$provider;InstallerPlugin=$installer;ReconciliationPlugin=$reconciliation;Errors=@();Warnings=@();LogEvents=@()} }
            Mock Invoke-WintainiumProviderOperation { $release }
            Mock Get-WintainiumInstalledApplicationState { [pscustomobject]@{ApplicationId='example.app';InstallationState='NotInstalled'} }
            Mock Get-WintainiumApplicationInstallDecision { $decision }
            Mock New-WintainiumDownloadRequest { [pscustomobject]@{OperationId=$operationId;SelectedRelease=$decision.SelectedRelease;SelectedArtifact=$decision.SelectedArtifact} }
            Mock Invoke-WintainiumDownload { $download }
            Mock Invoke-WintainiumArtifactVerification { $verification }
            Mock Select-WintainiumInstaller { $selection }
            Mock New-WintainiumInstallerRequest { [pscustomobject]@{IsValid=$true;Request=[pscustomobject]@{OperationId=$operationId;DownloadOperationId=$operationId;Manifest=$manifest;Installer=$manifest.Installer;Artifact=[pscustomobject]@{Path='C:\downloads\app.exe';Uri=$decision.SelectedArtifact.Uri;FileName='app.exe'}};Errors=@()} }
            Mock New-WintainiumInstallerInvocation { [pscustomobject]@{IsValid=$true;Invocation=[pscustomobject]@{OperationId=$operationId;PluginId='installer';ArtifactPath='C:\downloads\app.exe';ArtifactFormat='exe';Settings=@{}};Error=$null} }
            Mock Invoke-WintainiumInstallerOperation { $installation }
            Mock Invoke-WintainiumReconciliationOperation { throw 'reconciliation must not execute after installer failure' }
            Mock Invoke-WintainiumDownloadArtifactCleanup { [pscustomobject]@{IsSuccessful=$true;Status='Cleaned'} }

            $result = Invoke-WintainiumApplicationLifecycle -ManifestPath 'C:\example.json' -StateRoot 'C:\state' -MachineArchitecture x64 -DownloadRoot 'C:\downloads' -OperationKind Install

            $result.IsSuccessful | Should -BeFalse
            $result.State.Status | Should -Be 'Failed'
            $result.State.FailedStage.Name | Should -Be 'Installation'
            $result.Error.Code | Should -Be 'OrchestrationStageExecutionFailed'
            Should -Invoke Invoke-WintainiumInstallerOperation -Times 1 -Exactly
            Should -Invoke Invoke-WintainiumReconciliationOperation -Times 0 -Exactly
        }
    }

    It 'honors cancellation before first-install stage execution without invoking lifecycle stages' {
        InModuleScope Wintainium.Core {
            $operationId = [guid]::NewGuid().ToString()
            $manifest = [pscustomobject]@{
                Id='example.app'
                Source=[pscustomobject]@{pluginId='provider';requiredContractVersion='1';settings=@{}}
                Installer=[pscustomobject]@{pluginId='installer';requiredContractVersion='1';settings=@{}}
                Reconciliation=[pscustomobject]@{pluginId='reconciliation';requiredContractVersion='1';settings=@{}}
                Release=[pscustomobject]@{channel='stable'}
                Artifact=[pscustomobject]@{formats=@('exe');architectures=@('x64');allowUnknownArchitecture=$false}
            }
            $cts = [System.Threading.CancellationTokenSource]::new()
            try {
                $cts.Cancel()

                Mock New-WintainiumOrchestrationRequest { [pscustomobject]@{IsValid=$true;Request=[pscustomobject]@{OperationId=$operationId;ManifestPath='C:\example.json';MachineArchitecture='x64';DownloadRoot='C:\downloads'};Errors=@()} }
                Mock New-WintainiumOrchestrationStagePlan { [pscustomobject]@{IsValid=$true;Plan=[pscustomobject]@{OperationId=$operationId;Stages=@([pscustomobject]@{Sequence=1;Name='ManifestValidation'})};Errors=@()} }
                Mock Get-WintainiumEnvironment { [pscustomobject]@{MachineArchitecture='x64'} }
                Mock Invoke-WintainiumDownloadArtifactCleanup { [pscustomobject]@{IsSuccessful=$true;Status='Cleaned'} }
                Mock Test-WintainiumApplicationDefinition { throw 'stage executor must not run' }

                $result = Invoke-WintainiumApplicationLifecycle -ManifestPath 'C:\example.json' -StateRoot 'C:\state' -MachineArchitecture x64 -DownloadRoot 'C:\downloads' -OperationKind Install -CancellationToken $cts.Token

                $result.IsSuccessful | Should -BeFalse
                $result.WasCancelled | Should -BeTrue
                $result.Error.Code | Should -Be 'OrchestrationWorkflowCancelled'
                $result.State.Status | Should -Be 'Pending'
                Should -Invoke Test-WintainiumApplicationDefinition -Times 0 -Exactly
            }
            finally {
                $cts.Dispose()
            }
        }
    }
}

Describe 'Wintainium installer reboot outcome projection' {
    It 'surfaces successful MSI reboot outcomes as lifecycle warnings' {
        InModuleScope Wintainium.Core {
            foreach ($case in @(
                [pscustomobject]@{ ExitCode=3010; RebootInitiated=$false; WarningCode='InstallerRebootRequired'; MessagePattern='system restart is required' },
                [pscustomobject]@{ ExitCode=1641; RebootInitiated=$true; WarningCode='InstallerRebootInitiated'; MessagePattern='initiated a system restart' }
            )) {
                $lifecycle = [pscustomobject]@{
                    OperationId='msi-reboot-projection'
                    IsSuccessful=$true
                    WasCancelled=$false
                    StageResults=@(
                        [pscustomobject]@{
                            Stage=[pscustomobject]@{ Sequence=7; Name='Installation' }
                            Execution=[pscustomobject]@{
                                Result=[pscustomobject]@{
                                    Status='Completed'
                                    IsSuccessful=$true
                                    ExitCode=$case.ExitCode
                                    RebootRequired=$true
                                    RebootInitiated=$case.RebootInitiated
                                }
                            }
                        }
                    )
                    Error=$null
                }

                $result = ConvertTo-WintainiumPublicApplicationLifecycleResult -LifecycleResult $lifecycle

                $result.IsSuccessful | Should -BeTrue
                $warning = @($result.Warnings | Where-Object Code -eq $case.WarningCode)
                $warning.Count | Should -Be 1
                $warning[0].Message | Should -Match $case.MessagePattern
            }
        }
    }
}

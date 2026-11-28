$testRoot = Split-Path -Parent $PSScriptRoot
$modulePath = Join-Path (Split-Path -Parent $testRoot) 'core/Wintainium.Core/Wintainium.Core.psd1'
Import-Module $modulePath -Force

Describe 'Wintainium final update decision' {
    It 'returns an update target for a newer eligible release with a selectable artifact' {
        $manifest=[pscustomobject]@{ Id='example.app'; Release=[pscustomobject]@{channel='stable'}; artifact=[pscustomobject]@{formats=@('msi');architectures=@('x64','neutral');allowUnknownArchitecture=$false} }
        $state=[pscustomobject]@{ ApplicationId='example.app'; Version='1.0.0'; Architecture='x64'; Channel='stable'; InstallationState='Installed' }
        $provider=[pscustomobject]@{ IsSuccessful=$true; Releases=@([pscustomobject]@{ReleaseId='release-2';Version='2.0.0';Channel='stable';Deprecated=$false;Artifacts=@([pscustomobject]@{Uri='https://example.test/app.msi';Format='msi';Architecture='x64'})}) }
        $decisionInput=[pscustomobject]@{Manifest=$manifest;InstalledState=$state;ProviderResult=$provider}
        $result=InModuleScope Wintainium.Core -Parameters @{DecisionInput=$decisionInput} { param($DecisionInput) Get-WintainiumUpdateDecision -UpdateDecisionInput $DecisionInput -MachineArchitecture 'x64' }
        $result.Status | Should -Be 'UpdateAvailable'
        $result.IsUpdateAvailable | Should -BeTrue
        $result.SelectedRelease.ReleaseId | Should -Be 'release-2'
        $result.SelectedArtifact.Uri | Should -Be 'https://example.test/app.msi'
        $result.ReleaseEligibility.IsDeterministic | Should -BeTrue
        $result.TargetResolution.ReasonCode | Should -Be 'TargetSelected'
    }

    It 'uses the supplied Core environment machine architecture for artifact selection' {
        $manifest=[pscustomobject]@{ Id='example.app'; Release=[pscustomobject]@{channel='stable'}; artifact=[pscustomobject]@{formats=@('msi');architectures=@('x64','arm64');allowUnknownArchitecture=$false} }
        $state=[pscustomobject]@{ ApplicationId='example.app'; Version='1.0.0'; Architecture='x64'; Channel='stable'; InstallationState='Installed' }
        $provider=[pscustomobject]@{ IsSuccessful=$true; Releases=@([pscustomobject]@{ReleaseId='release-2';Version='2.0.0';Channel='stable';Deprecated=$false;Artifacts=@([pscustomobject]@{Uri='https://example.test/app-arm64.msi';Format='msi';Architecture='arm64'})}) }
        $decisionInput=[pscustomobject]@{Manifest=$manifest;InstalledState=$state;ProviderResult=$provider}
        $environment=[pscustomobject]@{ OperatingSystem='Windows'; OperatingSystemVersion='10.0.26100.1'; OperatingSystemBuild=26100; MachineArchitecture='arm64'; ProcessArchitecture='x64' }
        $result=InModuleScope Wintainium.Core -Parameters @{DecisionInput=$decisionInput;Environment=$environment} {
            param($DecisionInput,$Environment)
            Get-WintainiumUpdateDecision -UpdateDecisionInput $DecisionInput -MachineArchitecture 'x64' -Environment $Environment
        }
        $result.Status | Should -Be 'UpdateAvailable'
        $result.SelectedArtifact.Architecture | Should -Be 'arm64'
    }

    It 'recognizes a newer dotted numeric release with a trailing letter suffix' {
        $manifest=[pscustomobject]@{ Id='attribute-changer'; Release=[pscustomobject]@{channel='stable'}; artifact=[pscustomobject]@{formats=@('exe');architectures=@('x64','neutral');allowUnknownArchitecture=$false} }
        $state=[pscustomobject]@{ ApplicationId='attribute-changer'; Version='11.40b'; Architecture='x64'; Channel='stable'; InstallationState='Installed' }
        $provider=[pscustomobject]@{ IsSuccessful=$true; Releases=@([pscustomobject]@{ReleaseId='attribute-changer-11.50a';Version='11.50a';Channel='stable';Deprecated=$false;Artifacts=@([pscustomobject]@{Uri='https://example.test/attribute-changer.exe';Format='exe';Architecture='x64'})}) }
        $decisionInput=[pscustomobject]@{Manifest=$manifest;InstalledState=$state;ProviderResult=$provider}
        $result=InModuleScope Wintainium.Core -Parameters @{DecisionInput=$decisionInput} { param($DecisionInput) Get-WintainiumUpdateDecision -UpdateDecisionInput $DecisionInput -MachineArchitecture 'x64' }
        $result.Status | Should -Be 'UpdateAvailable'
        $result.IsUpdateAvailable | Should -BeTrue
        $result.SelectedRelease.Version | Should -Be '11.50a'
        $result.ReleaseEligibility.Observations[0].VersionComparison.Comparison | Should -Be 'Greater'
    }

    It 'recognizes Core Temp 1.21 as newer than installed version 1.20.1' {
        $manifest=[pscustomobject]@{ Id='web.www.alcpu.com.coretemp'; Release=[pscustomobject]@{channel='stable'}; artifact=[pscustomobject]@{formats=@('exe','zip');architectures=@('x64','x86','neutral');allowUnknownArchitecture=$false} }
        $state=[pscustomobject]@{ ApplicationId='web.www.alcpu.com.coretemp'; Version='1.20.1'; Architecture='x64'; Channel='stable'; InstallationState='Installed' }
        $provider=[pscustomobject]@{ IsSuccessful=$true; Status='Success'; Releases=@([pscustomobject]@{ReleaseId='coretemp-1.21';Version='1.21';Channel='stable';Deprecated=$false;Artifacts=@([pscustomobject]@{Uri='https://www.alcpu.com/CoreTemp/Core-Temp-setup-v1.21.exe';Format='exe';Architecture='x64'})}) }
        $decisionInput=[pscustomobject]@{Manifest=$manifest;InstalledState=$state;ProviderResult=$provider}
        $result=InModuleScope Wintainium.Core -Parameters @{DecisionInput=$decisionInput} { param($DecisionInput) Get-WintainiumUpdateDecision -UpdateDecisionInput $DecisionInput -MachineArchitecture 'x64' }
        $result.Status | Should -Be 'UpdateAvailable'
        $result.SelectedRelease.Version | Should -Be '1.21'
        $result.ReleaseEligibility.Observations[0].VersionComparison.Comparison | Should -Be 'Greater'
    }

    It 'returns an indeterminate decision when release eligibility lacks trustworthy channel evidence' {
        $manifest=[pscustomobject]@{ Id='example.app'; Release=[pscustomobject]@{channel='stable'}; artifact=[pscustomobject]@{formats=@('msi');architectures=@('x64','neutral');allowUnknownArchitecture=$false} }
        $state=[pscustomobject]@{ ApplicationId='example.app'; Version='1.0.0'; Architecture='x64'; Channel='stable'; InstallationState='Installed' }
        $provider=[pscustomobject]@{ IsSuccessful=$true; Releases=@([pscustomobject]@{ReleaseId='release-2';Version='2.0.0';Channel='unknown';Deprecated=$false;Artifacts=@([pscustomobject]@{Uri='https://example.test/app.msi';Format='msi';Architecture='x64'})}) }
        $decisionInput=[pscustomobject]@{Manifest=$manifest;InstalledState=$state;ProviderResult=$provider}
        $result=InModuleScope Wintainium.Core -Parameters @{DecisionInput=$decisionInput} { param($DecisionInput) Get-WintainiumUpdateDecision -UpdateDecisionInput $DecisionInput -MachineArchitecture 'x64' }
        $result.Status | Should -Be 'DecisionIndeterminate'
        $result.IsUpdateAvailable | Should -BeNullOrEmpty
        $result.ReasonCode | Should -Be 'ReleaseEligibilityIndeterminate'
        $result.ReleaseEligibility.Observations[0].ReasonCode | Should -Be 'UnknownReleaseChannel'
        $result.IsDeterministic | Should -BeFalse
    }

    It 'does not treat a successful discovery with no releases as proof that the app is up to date' {
        $manifest=[pscustomobject]@{ Id='example.app'; Release=[pscustomobject]@{channel='stable'}; artifact=[pscustomobject]@{formats=@('exe');architectures=@('x64','neutral');allowUnknownArchitecture=$false} }
        $state=[pscustomobject]@{ ApplicationId='example.app'; Version='26.5.2'; Architecture='x64'; Channel='stable'; InstallationState='Installed' }
        $provider=[pscustomobject]@{ IsSuccessful=$true; Status='NoReleasesFound'; Releases=@() }
        $decisionInput=[pscustomobject]@{Manifest=$manifest;InstalledState=$state;ProviderResult=$provider}
        $result=InModuleScope Wintainium.Core -Parameters @{DecisionInput=$decisionInput} { param($DecisionInput) Get-WintainiumUpdateDecision -UpdateDecisionInput $DecisionInput -MachineArchitecture 'x64' }
        $result.Status | Should -Be 'DecisionIndeterminate'
        $result.IsUpdateAvailable | Should -BeNullOrEmpty
        $result.ReasonCode | Should -Be 'NoReleaseEvidence'
        $result.IsDeterministic | Should -BeFalse
    }

    It 'returns no update when discovery succeeds but no release is eligible' {
        $manifest=[pscustomobject]@{ Id='example.app'; Release=[pscustomobject]@{channel='stable'}; artifact=[pscustomobject]@{formats=@('msi');architectures=@('x64','neutral');allowUnknownArchitecture=$false} }
        $state=[pscustomobject]@{ ApplicationId='example.app'; Version='2.0.0'; Architecture='x64'; Channel='stable'; InstallationState='Installed' }
        $provider=[pscustomobject]@{ IsSuccessful=$true; Releases=@([pscustomobject]@{ReleaseId='release-1';Version='1.0.0';Channel='stable';Deprecated=$false;Artifacts=@()}) }
        $decisionInput=[pscustomobject]@{Manifest=$manifest;InstalledState=$state;ProviderResult=$provider}
        $result=InModuleScope Wintainium.Core -Parameters @{DecisionInput=$decisionInput} { param($DecisionInput) Get-WintainiumUpdateDecision -UpdateDecisionInput $DecisionInput -MachineArchitecture 'x64' }
        $result.Status | Should -Be 'NoUpdateAvailable'
        $result.IsUpdateAvailable | Should -BeFalse
        $result.ReasonCode | Should -Be 'NoEligibleRelease'
        $result.SelectedRelease | Should -BeNullOrEmpty
    }

    It 'returns no update when eligible releases have no selectable artifact' {
        $manifest=[pscustomobject]@{ Id='example.app'; Release=[pscustomobject]@{channel='stable'}; artifact=[pscustomobject]@{formats=@('msi');architectures=@('x64','neutral');allowUnknownArchitecture=$false} }
        $state=[pscustomobject]@{ ApplicationId='example.app'; Version='1.0.0'; Architecture='x64'; Channel='stable'; InstallationState='Installed' }
        $provider=[pscustomobject]@{ IsSuccessful=$true; Releases=@([pscustomobject]@{ReleaseId='release-2';Version='2.0.0';Channel='stable';Deprecated=$false;Artifacts=@([pscustomobject]@{Uri='https://example.test/app.zip';Format='zip';Architecture='x64'})}) }
        $decisionInput=[pscustomobject]@{Manifest=$manifest;InstalledState=$state;ProviderResult=$provider}
        $result=InModuleScope Wintainium.Core -Parameters @{DecisionInput=$decisionInput} { param($DecisionInput) Get-WintainiumUpdateDecision -UpdateDecisionInput $DecisionInput -MachineArchitecture 'x64' }
        $result.Status | Should -Be 'UpdateAvailableNoSelectableArtifact'
        $result.IsUpdateAvailable | Should -BeTrue
        $result.ReasonCode | Should -Be 'UpdateAvailableNoSelectableArtifact'
        $result.SelectedRelease | Should -BeNullOrEmpty
        $result.TargetResolution.Observations[0].ArtifactSelection.SelectedArtifact | Should -BeNullOrEmpty
    }

    It 'reports a newer release when artifact architecture is unresolved' {
        $manifest=[pscustomobject]@{ Id='example.app'; Release=[pscustomobject]@{channel='stable'}; artifact=[pscustomobject]@{formats=@('exe');architectures=@('x64','neutral');allowUnknownArchitecture=$false} }
        $state=[pscustomobject]@{ ApplicationId='example.app'; Version='1.0.0'; Architecture='x64'; Channel='stable'; InstallationState='Installed' }
        $provider=[pscustomobject]@{ IsSuccessful=$true; Releases=@([pscustomobject]@{ReleaseId='release-2';Version='2.0.0';Channel='stable';Deprecated=$false;Artifacts=@([pscustomobject]@{Uri='https://example.test/Setup.exe';Format='exe';Architecture='unknown'})}) }
        $decisionInput=[pscustomobject]@{Manifest=$manifest;InstalledState=$state;ProviderResult=$provider}
        $result=InModuleScope Wintainium.Core -Parameters @{DecisionInput=$decisionInput} { param($DecisionInput) Get-WintainiumUpdateDecision -UpdateDecisionInput $DecisionInput -MachineArchitecture 'x64' }
        $result.Status | Should -Be 'UpdateAvailableNoSelectableArtifact'
        $result.IsUpdateAvailable | Should -BeTrue
        $result.ReasonCode | Should -Be 'UpdateAvailableArchitectureUnresolved'
        $result.Reason | Should -Match 'architecture could not be established safely'
        $result.TargetResolution.Observations[0].ArtifactSelection.Observations[0].Architecture | Should -Be 'unknown'
        $result.TargetResolution.Observations[0].ArtifactSelection.SelectedArtifact | Should -BeNullOrEmpty
    }

    It 'does not make an update decision after unsuccessful provider discovery' {
        $decisionInput=[pscustomobject]@{Manifest=[pscustomobject]@{Id='example.app'};InstalledState=[pscustomobject]@{ApplicationId='example.app';InstallationState='Installed'};ProviderResult=[pscustomobject]@{IsSuccessful=$false;Releases=@()}}
        $result=InModuleScope Wintainium.Core -Parameters @{DecisionInput=$decisionInput} { param($DecisionInput) Get-WintainiumUpdateDecision -UpdateDecisionInput $DecisionInput -MachineArchitecture 'x64' }
        $result.Status | Should -Be 'ProviderDiscoveryUnsuccessful'
        $result.IsUpdateAvailable | Should -BeNullOrEmpty
        $result.ReasonCode | Should -Be 'ProviderDiscoveryUnsuccessful'
    }

    It 'does not turn a not-installed application into an update' {
        $decisionInput=[pscustomobject]@{Manifest=[pscustomobject]@{Id='example.app'};InstalledState=[pscustomobject]@{ApplicationId='example.app';InstallationState='NotInstalled'};ProviderResult=[pscustomobject]@{IsSuccessful=$true;Releases=@()}}
        $result=InModuleScope Wintainium.Core -Parameters @{DecisionInput=$decisionInput} { param($DecisionInput) Get-WintainiumUpdateDecision -UpdateDecisionInput $DecisionInput -MachineArchitecture 'x64' }
        $result.Status | Should -Be 'ApplicationNotInstalled'
        $result.IsUpdateAvailable | Should -BeFalse
    }
}

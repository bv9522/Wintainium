function Get-WintainiumUpdateDecision {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [psobject]$UpdateDecisionInput,
        [Parameter(Mandatory)] [string]$MachineArchitecture,
        [Parameter()] [psobject]$Environment
    )

    if ($null -eq $UpdateDecisionInput) { throw [System.ArgumentNullException]::new('UpdateDecisionInput') }
    if ([string]::IsNullOrWhiteSpace($MachineArchitecture)) { throw [System.ArgumentException]::new('MachineArchitecture must not be empty.') }

    if ($null -eq $Environment) {
        $Environment = Get-WintainiumEnvironment -Overrides ([pscustomobject]@{ MachineArchitecture=$MachineArchitecture })
    }

    if ($Environment.PSObject.Properties.Name -notcontains 'MachineArchitecture' -or [string]::IsNullOrWhiteSpace([string]$Environment.MachineArchitecture)) {
        throw [System.ArgumentException]::new('Environment must contain a non-empty MachineArchitecture.')
    }

    $manifest = $UpdateDecisionInput.Manifest
    $installedState = $UpdateDecisionInput.InstalledState
    $providerResult = $UpdateDecisionInput.ProviderResult
    $base = [ordered]@{
        SelectedRelease = $null
        SelectedArtifact = $null
        ReleaseEligibility = $null
        TargetResolution = $null
    }

    if ($installedState.InstallationState -eq 'NotInstalled') {
        $base['Status']='ApplicationNotInstalled'; $base['IsUpdateAvailable']=$false; $base['ReasonCode']='ApplicationNotInstalled'; $base['Reason']='The application is not installed, so no update decision is made.'; $base['IsDeterministic']=$true
        return [pscustomobject]$base
    }

    if ($installedState.InstallationState -ne 'Installed') {
        $base['Status']='DecisionIndeterminate'; $base['IsUpdateAvailable']=$null; $base['ReasonCode']='InstalledStateUnknown'; $base['Reason']='Installed application state is not known well enough to make an update decision.'; $base['IsDeterministic']=$false
        return [pscustomobject]$base
    }

    if (-not [bool]$providerResult.IsSuccessful) {
        $base['Status']='ProviderDiscoveryUnsuccessful'; $base['IsUpdateAvailable']=$null; $base['ReasonCode']='ProviderDiscoveryUnsuccessful'; $base['Reason']='Provider discovery did not complete successfully.'; $base['IsDeterministic']=$false
        return [pscustomobject]$base
    }

    # A successful provider response with no discovered releases is not proof that the installed version is current.
    # In particular, generic landing pages may expose downloads without versioned release evidence.
    if ($providerResult.PSObject.Properties.Name -contains 'Status' -and [string]$providerResult.Status -eq 'NoReleasesFound' -and @($providerResult.Releases).Count -eq 0) {
        $base['Status']='DecisionIndeterminate'; $base['IsUpdateAvailable']=$null; $base['ReasonCode']='NoReleaseEvidence'; $base['Reason']='The provider did not discover versioned releases, so update availability cannot be determined.'; $base['IsDeterministic']=$false
        return [pscustomobject]$base
    }

    $eligibility = Get-WintainiumEligibleRelease -Releases @($providerResult.Releases) -Manifest $manifest -InstalledState $installedState
    $target = Resolve-WintainiumUpdateTarget -EligibleReleases @($eligibility.EligibleReleases) -Manifest $manifest -MachineArchitecture ([string]$Environment.MachineArchitecture) -Environment $Environment
    $base.ReleaseEligibility = $eligibility
    $base.TargetResolution = $target

    if ($target.ReasonCode -eq 'TargetSelected') {
        $base['SelectedRelease']=$target.SelectedRelease; $base['SelectedArtifact']=$target.SelectedArtifact; $base['Status']='UpdateAvailable'; $base['IsUpdateAvailable']=$true; $base['ReasonCode']='UpdateAvailable'; $base['Reason']='A newer eligible release with a selectable artifact is available.'; $base['IsDeterministic']=$true
        return [pscustomobject]$base
    }

    if ($target.ReasonCode -eq 'VersionRankingUnknown') {
        $base['Status']='DecisionIndeterminate'; $base['IsUpdateAvailable']=$null; $base['ReasonCode']='VersionRankingUnknown'; $base['Reason']='Selectable release versions cannot be ranked without guessing.'; $base['IsDeterministic']=$false
        return [pscustomobject]$base
    }

    $unknownEligibilityReasons = @(
        'UnknownReleaseChannel',
        'InvalidReleasePolicy',
        'InsufficientVersionData',
        'VersionComparisonUnknown'
    )
    $indeterminateObservations = @($eligibility.Observations | Where-Object {
        -not $_.Eligible -and $_.ReasonCode -in $unknownEligibilityReasons
    })
    if (@($eligibility.EligibleReleases).Count -eq 0 -and $indeterminateObservations.Count -gt 0) {
        $base['Status']='DecisionIndeterminate'
        $base['IsUpdateAvailable']=$null
        $base['ReasonCode']='ReleaseEligibilityIndeterminate'
        $base['Reason']='Release discovery returned candidates, but one or more candidates could not be safely evaluated for update eligibility.'
        $base['IsDeterministic']=$false
        return [pscustomobject]$base
    }

    if (@($eligibility.EligibleReleases).Count -gt 0 -and $target.ReasonCode -eq 'NoSelectableArtifact') {
        $unresolvedArchitecture = @($target.Observations | ForEach-Object { $_.ArtifactSelection.Observations } | Where-Object { $_.Architecture -eq 'unknown' }).Count -gt 0
        $reasonCode = if ($unresolvedArchitecture) { 'UpdateAvailableArchitectureUnresolved' } else { 'UpdateAvailableNoSelectableArtifact' }
        $reason = if ($unresolvedArchitecture) {
            'A newer eligible release exists, but artifact architecture could not be established safely. No installer was selected.'
        } else {
            'A newer eligible release exists, but none of its artifacts is permitted for this machine. No installer was selected.'
        }
        $base['Status']='UpdateAvailableNoSelectableArtifact'; $base['IsUpdateAvailable']=$true; $base['ReasonCode']=$reasonCode; $base['Reason']=$reason; $base['IsDeterministic']=$true
        return [pscustomobject]$base
    }

    $reasonCode = if (@($eligibility.EligibleReleases).Count -eq 0) { 'NoEligibleRelease' } else { 'NoSelectableArtifact' }
    $reason = if ($reasonCode -eq 'NoEligibleRelease') { 'No discovered release is eligible as an update.' } else { 'Eligible releases exist, but none has a selectable artifact.' }
    $base['Status']='NoUpdateAvailable'; $base['IsUpdateAvailable']=$false; $base['ReasonCode']=$reasonCode; $base['Reason']=$reason; $base['IsDeterministic']=$true
    [pscustomobject]$base
}

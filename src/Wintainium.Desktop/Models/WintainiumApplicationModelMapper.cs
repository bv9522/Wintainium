using System.Collections;
using System.Management.Automation;

namespace Wintainium.Desktop.Models;

internal static class WintainiumApplicationModelMapper
{
    public static WintainiumApplicationCollectionResult MapManifestResult(PSObject result)
    {
        ArgumentNullException.ThrowIfNull(result);

        var operationId = GetRequiredString(result, "OperationId");
        var manifests = GetCollection(result, "Manifests");
        var manifestPaths = GetCollection(result, "ManifestPaths");

        var applications = manifests
            .Select((manifest, index) => MapManifest(
                manifest,
                index < manifestPaths.Count ? GetNullableString(manifestPaths[index], null) : null))
            .ToArray();

        return new WintainiumApplicationCollectionResult(
            OperationId: operationId,
            IsSuccessful: GetBoolean(result, "IsSuccessful"),
            Applications: applications,
            Errors: GetDiagnostics(result, "Errors"),
            Warnings: GetDiagnostics(result, "Warnings"),
            OperationState: WintainiumOperationStateMapper.Map(result).State,
            LogEvents: WintainiumOperationLogEventMapper.MapCollection(result));
    }

    private static WintainiumApplicationModel MapManifest(PSObject manifest, string? manifestPath)
    {
        var applicationId = GetRequiredString(manifest, "Id");
        var name = GetRequiredString(manifest, "Name");

        return new WintainiumApplicationModel(
            ApplicationId: applicationId,
            Name: name,
            Description: GetNullableString(manifest, "Description"),
            Homepage: GetNullableString(manifest, "Homepage"),
            Publisher: GetNullableString(manifest, "Publisher"),
            IconUri: GetIconUri(manifest),
            AutomaticIconUri: GetAutomaticIconUri(manifest),
            IconSource: GetIconSource(manifest),
            InstallationState: WintainiumInstallationState.Unknown,
            InstalledVersion: null,
            AvailableVersion: null,
            LastUpdated: null,
            UpdateStatus: WintainiumUpdateStatus.Unknown,
            SourceProviderId: GetSourceProviderId(manifest),
            ManifestPath: manifestPath);
    }

    private static WintainiumIconSource GetIconSource(PSObject manifest)
    {
        var icon = GetProperty(manifest, "icon");
        if (icon is null)
            return WintainiumIconSource.None;

        if (!string.IsNullOrWhiteSpace(GetObjectMemberString(icon, "overrideUri")))
            return WintainiumIconSource.Custom;

        return string.IsNullOrWhiteSpace(GetObjectMemberString(icon, "automaticUri"))
            ? WintainiumIconSource.None
            : WintainiumIconSource.WintainiumSourced;
    }

    private static string? GetAutomaticIconUri(PSObject manifest)
    {
        var icon = GetProperty(manifest, "icon");
        return icon is null ? null : GetObjectMemberString(icon, "automaticUri");
    }

    private static string? GetIconUri(PSObject manifest)
    {
        var icon = GetProperty(manifest, "icon");
        if (icon is null)
            return null;

        return GetObjectMemberString(icon, "overrideUri")
            ?? GetObjectMemberString(icon, "automaticUri");
    }

    private static string? GetSourceProviderId(PSObject manifest)
    {
        var source = GetProperty(manifest, "Source");
        if (source is null)
            return null;

        // Source is declarative manifest data. Depending on how PowerShell materializes
        // the object at the hosting boundary, it may arrive as a PSObject wrapping an
        // IDictionary rather than exposing dictionary keys through PSObject.Properties.
        // Read the declared pluginId without reshaping or interpreting the manifest.
        return GetObjectMemberString(source, "pluginId");
    }

    private static string? GetObjectMemberString(PSObject source, string memberName)
    {
        for (var current = source; current is not null;)
        {
            var property = current.Properties[memberName];
            if (property?.Value is not null)
            {
                var value = Convert.ToString(property.Value);
                if (!string.IsNullOrWhiteSpace(value))
                    return value;
            }

            if (current.BaseObject is IDictionary dictionary)
            {
                foreach (DictionaryEntry entry in dictionary)
                {
                    if (string.Equals(
                        Convert.ToString(entry.Key),
                        memberName,
                        StringComparison.OrdinalIgnoreCase))
                    {
                        var value = entry.Value is null ? null : Convert.ToString(entry.Value);
                        if (!string.IsNullOrWhiteSpace(value))
                            return value;
                    }
                }

                return null;
            }

            if (current.BaseObject is PSObject nested)
            {
                current = nested;
                continue;
            }

            return null;
        }

        return null;
    }

    public static WintainiumInstalledStateObservation? MapInstalledStateResult(PSObject result)
    {
        ArgumentNullException.ThrowIfNull(result);

        var stateValue = result.Properties["State"]?.Value;
        if (stateValue is null)
            return null;

        var state = PSObject.AsPSObject(stateValue);
        var installationStateText = GetRequiredString(state, "InstallationState");
        if (!Enum.TryParse<WintainiumInstallationState>(installationStateText, ignoreCase: false, out var installationState))
            throw new InvalidOperationException($"Core result returned unknown InstallationState '{installationStateText}'.");

        return new WintainiumInstalledStateObservation(
            GetRequiredString(state, "ApplicationId"),
            installationState,
            GetNullableString(state, "Version"),
            GetNullableString(state, "VersionSource"),
            GetNullableString(state, "Architecture"),
            GetNullableString(state, "Channel"),
            GetNullableString(state, "InstallationLocation"));
    }

    public static WintainiumApplicationModel ApplyInstalledState(
        WintainiumApplicationModel application,
        WintainiumInstalledStateObservation? state)
    {
        ArgumentNullException.ThrowIfNull(application);

        if (state is null)
            return application;

        if (!string.Equals(application.ApplicationId, state.ApplicationId, StringComparison.Ordinal))
            throw new InvalidOperationException($"Installed-state ApplicationId '{state.ApplicationId}' does not match manifest ApplicationId '{application.ApplicationId}'.");

        return application with
        {
            InstallationState = state.InstallationState,
            InstalledVersion = state.Version,
            AvailableVersion = state.InstallationState == WintainiumInstallationState.NotInstalled
                ? null
                : application.AvailableVersion,
            UpdateStatus = state.InstallationState == WintainiumInstallationState.NotInstalled
                ? WintainiumUpdateStatus.NotInstalled
                : application.UpdateStatus,
            InstalledState = state
        };
    }

    public static WintainiumApplicationModel ApplyUpdateDecision(
        WintainiumApplicationModel application,
        WintainiumApplicationUpdateDecisionResult decisionResult)
    {
        ArgumentNullException.ThrowIfNull(application);
        ArgumentNullException.ThrowIfNull(decisionResult);

        var decision = decisionResult.Decision;
        if (!decisionResult.IsSuccessful || decision is null)
        {
            return application with
            {
                AvailableVersion = null,
                UpdateStatus = application.InstallationState == WintainiumInstallationState.NotInstalled
                    ? WintainiumUpdateStatus.NotInstalled
                    : WintainiumUpdateStatus.Unknown
            };
        }

        if (decision.IsUpdateAvailable == true)
        {
            var status = string.Equals(decision.ReasonCode, "UpdateAvailableArchitectureUnresolved", StringComparison.Ordinal)
                || string.Equals(decision.ReasonCode, "UpdateAvailableNoSelectableArtifact", StringComparison.Ordinal)
                ? WintainiumUpdateStatus.UpdateAvailableNoSelectableArtifact
                : WintainiumUpdateStatus.UpdateAvailable;
            return application with
            {
                AvailableVersion = decision.SelectedRelease?.Version,
                UpdateStatus = status
            };
        }

        if (decision.IsUpdateAvailable == false &&
            application.InstallationState == WintainiumInstallationState.Installed)
        {
            return application with
            {
                AvailableVersion = null,
                UpdateStatus = WintainiumUpdateStatus.UpToDate
            };
        }

        return application with
        {
            AvailableVersion = null,
            UpdateStatus = application.InstallationState == WintainiumInstallationState.NotInstalled
                ? WintainiumUpdateStatus.NotInstalled
                : WintainiumUpdateStatus.Unknown
        };
    }

    public static IReadOnlyList<WintainiumOperationDiagnostic> GetDiagnostics(PSObject source, string propertyName) =>
        WintainiumOperationDiagnosticMapper.MapCollection(source, propertyName);

    private static List<PSObject> GetCollection(PSObject source, string propertyName)
    {
        var value = GetProperty(source, propertyName);
        if (value is null) return [];

        if (value.BaseObject is IEnumerable enumerable and not string)
        {
            return enumerable.Cast<object>()
                .Select(item => item as PSObject ?? PSObject.AsPSObject(item))
                .ToList();
        }

        return [value];
    }

    private static PSObject? GetProperty(PSObject source, string propertyName)
    {
        // PowerShell may materialize nested manifest objects as dictionaries at the
        // SDK boundary. Prefer the actual dictionary key when present, then fall
        // back to PowerShell's adapted property surface.
        if (source.BaseObject is IDictionary dictionary)
        {
            foreach (DictionaryEntry entry in dictionary)
            {
                if (string.Equals(
                    Convert.ToString(entry.Key),
                    propertyName,
                    StringComparison.OrdinalIgnoreCase))
                {
                    return entry.Value is null ? null : PSObject.AsPSObject(entry.Value);
                }
            }
        }

        var property = source.Properties[propertyName];
        return property?.Value is null ? null : PSObject.AsPSObject(property.Value);
    }

    private static string GetRequiredString(PSObject source, string propertyName)
    {
        var value = GetNullableString(source, propertyName);
        if (string.IsNullOrWhiteSpace(value))
            throw new InvalidOperationException($"Core result is missing required property '{propertyName}'.");
        return value;
    }

    private static string? GetNullableString(PSObject source, string? propertyName)
    {
        if (propertyName is null) return Convert.ToString(source.BaseObject);
        var property = source.Properties[propertyName];
        return property?.Value is null ? null : Convert.ToString(property.Value);
    }

    private static bool GetBoolean(PSObject source, string propertyName)
    {
        var property = source.Properties[propertyName];
        return property?.Value is not null && Convert.ToBoolean(property.Value);
    }
}
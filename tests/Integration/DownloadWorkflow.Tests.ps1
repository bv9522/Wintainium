BeforeAll {
    $script:testRoot = Split-Path -Path (Split-Path -Path $PSScriptRoot -Parent) -Parent
    $script:modulePath = Join-Path -Path $script:testRoot -ChildPath 'core/Wintainium.Core/Wintainium.Core.psd1'
    Import-Module $script:modulePath -Force

    if (-not ([System.Management.Automation.PSTypeName]'Wintainium.Tests.WorkflowHttpHandler').Type) {
        Add-Type -TypeDefinition @'
using System.Net.Http;
using System.Threading;
using System.Threading.Tasks;

namespace Wintainium.Tests
{
    public sealed class WorkflowHttpHandler : HttpMessageHandler
    {
        public HttpResponseMessage Response { get; }

        public WorkflowHttpHandler(HttpResponseMessage response)
        {
            Response = response;
        }

        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellationToken)
        {
            return Task.FromResult(Response);
        }
    }
}
'@
    }
}

Describe 'Core download workflow' {
    It 'carries a selected artifact through download, byte verification, and hash-bound static inspection' {
        $payloadPath = Join-Path $TestDrive 'expected-artifact.bin'
        [IO.File]::WriteAllText($payloadPath, 'fixture artifact')
        $expectedHash = (Get-FileHash -LiteralPath $payloadPath -Algorithm SHA256).Hash
        $decision = [pscustomobject]@{
            Status = 'UpdateAvailable'
            IsUpdateAvailable = $true
            SelectedRelease = [pscustomobject]@{ ReleaseId = 'fixture-release-1'; Version = '1.2.3' }
            SelectedArtifact = [pscustomobject]@{
                Uri = 'https://example.invalid/example-1.2.3-x64.zip'
                FileName = 'example-1.2.3-x64.zip'
                Format = 'zip'
                Architecture = 'x64'
                Hashes = @([pscustomobject]@{ Algorithm = 'SHA256'; Value = $expectedHash })
            }
        }

        $request = InModuleScope Wintainium.Core -Parameters @{ Decision = $decision } {
            param($Decision)
            New-WintainiumDownloadRequest -UpdateDecision $Decision
        }

        $root = Join-Path $TestDrive 'downloads'
        $response = [System.Net.Http.HttpResponseMessage]::new([System.Net.HttpStatusCode]::OK)
        $response.Content = [System.Net.Http.ByteArrayContent]::new([System.IO.File]::ReadAllBytes($payloadPath))
        $handler = [Wintainium.Tests.WorkflowHttpHandler]::new($response)
        $client = [System.Net.Http.HttpClient]::new($handler)
        try {
            $result = InModuleScope Wintainium.Core -Parameters @{ Request=$request; Root=$root; Client=$client } {
                param($Request,$Root,$Client)
                Mock Resolve-WintainiumDownloadTarget {
                    [pscustomobject]@{
                        Uri = $Request.SelectedArtifact.Uri
                        DownloadRoot = $Root
                        FileName = $Request.SelectedArtifact.FileName
                        DestinationPath = Join-Path $Root $Request.SelectedArtifact.FileName
                    }
                }
                Invoke-WintainiumDownload -DownloadRequest $Request -DownloadRoot $Root -HttpClient $Client
            }

            $result.OperationId | Should -Be $request.OperationId
            $result.Status | Should -Be 'Downloaded'
            $result.Uri | Should -Be $request.SelectedArtifact.Uri
            $result.FileName | Should -Be $request.SelectedArtifact.FileName
            Test-Path -LiteralPath $result.DestinationPath | Should -BeTrue
            [System.IO.File]::ReadAllText($result.DestinationPath) | Should -Be 'fixture artifact'

            $verification = InModuleScope Wintainium.Core -Parameters @{ DownloadResult = $result; SelectedArtifact = $request.SelectedArtifact } {
                param($DownloadResult, $SelectedArtifact)
                Invoke-WintainiumArtifactVerification -DownloadResult $DownloadResult -SelectedArtifact $SelectedArtifact
            }
            $verification.Status | Should -Be 'Verified'
            $verification.VerificationLevel | Should -Be 'Strong'
            $verification.ActualHash | Should -Be $expectedHash.ToUpperInvariant()

            $inspection = InModuleScope Wintainium.Core -Parameters @{ Path = $result.DestinationPath } {
                param($Path)
                Inspect-WintainiumArtifactStaticArchitecture -Path $Path -Format 'zip'
            }
            $inspection.SHA256 | Should -Be $verification.ActualHash
            $inspection.Status | Should -Be 'Unresolved'
            $inspection.ResolvedArchitecture | Should -BeNullOrEmpty()
        }
        finally {
            $client.Dispose()
            $response.Dispose()
        }
    }
}

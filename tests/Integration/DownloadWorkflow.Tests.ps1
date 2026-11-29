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
if (-not ([System.Management.Automation.PSTypeName]'Wintainium.Tests.WorkflowSequenceHttpHandler').Type) {
    Add-Type -TypeDefinition @'
using System.Collections.Generic;
using System.Net.Http;
using System.Threading;
using System.Threading.Tasks;

namespace Wintainium.Tests
{
    public sealed class WorkflowSequenceHttpHandler : HttpMessageHandler
    {
        private readonly Queue<HttpResponseMessage> _responses;
        public List<string> RequestedUris { get; private set; }

        public WorkflowSequenceHttpHandler(params HttpResponseMessage[] responses)
        {
            _responses = new Queue<HttpResponseMessage>(responses);
            RequestedUris = new List<string>();
        }

        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellationToken)
        {
            RequestedUris.Add(request.RequestUri.AbsoluteUri);
            if (_responses.Count == 0) throw new System.InvalidOperationException("No fixture HTTP response remains.");
            return Task.FromResult(_responses.Dequeue());
        }
    }
}
'@
}
}


Describe 'Core download workflow' {
    It 'resolves a SourceForge HTML mirror handoff and validates the mirror redirect domain before download' {
        $payload = [byte[]]@(0x4D,0x5A,0x90,0x00)
        $landingHtml = '<!doctype html><html><body>url=https://downloads.sourceforge.net/project/example/app.exe?ts=opaque&amp;use_mirror=gigenet&amp;r=</body></html>'

        $landingResponse = [System.Net.Http.HttpResponseMessage]::new([System.Net.HttpStatusCode]::OK)
        $landingResponse.Content = [System.Net.Http.StringContent]::new($landingHtml)
        $landingResponse.Content.Headers.ContentType = [System.Net.Http.Headers.MediaTypeHeaderValue]::Parse('text/html')

        $mirrorRedirect = [System.Net.Http.HttpResponseMessage]::new([System.Net.HttpStatusCode]::Found)
        $mirrorRedirect.Headers.Location = [Uri]'https://gigenet.dl.sourceforge.net/project/example/app.exe'

        $binaryResponse = [System.Net.Http.HttpResponseMessage]::new([System.Net.HttpStatusCode]::OK)
        $binaryResponse.Content = [System.Net.Http.ByteArrayContent]::new($payload)
        $binaryResponse.Content.Headers.ContentType = [System.Net.Http.Headers.MediaTypeHeaderValue]::Parse('application/octet-stream')

        $handler = [Wintainium.Tests.WorkflowSequenceHttpHandler]::new($landingResponse,$mirrorRedirect,$binaryResponse)
        $client = [System.Net.Http.HttpClient]::new($handler)
        $root = Join-Path $TestDrive 'sourceforge-downloads'
        $artifact = [pscustomobject]@{
            Uri='https://sourceforge.net/projects/example/files/app.exe/download'
            SourcePageUri='https://sourceforge.net/projects/example/files/'
            FileName='app.exe'
            Format='exe'
            Architecture='unknown'
            Hashes=@()
        }
        $manifest = [pscustomobject]@{
            Source=[pscustomobject]@{canonicalUri='https://sourceforge.net/projects/example/files/'}
            Artifact=[pscustomobject]@{
                acquisitionPolicy=[pscustomobject]@{mode='officialHttpsSourceAllowed';trustedRedirectHosts=@('dl.sourceforge.net')}
            }
        }
        $request = [pscustomobject]@{OperationId='sourceforge-mirror-operation';SelectedArtifact=$artifact;Manifest=$manifest}

        try {
            $result = InModuleScope Wintainium.Core -Parameters @{Request=$request;Root=$root;Client=$client} {
                param($Request,$Root,$Client)
                Mock Resolve-WintainiumDownloadTarget {
                    [pscustomobject]@{
                        Uri=$Request.SelectedArtifact.Uri
                        DownloadRoot=$Root
                        FileName=$Request.SelectedArtifact.FileName
                        DestinationPath=Join-Path $Root $Request.SelectedArtifact.FileName
                    }
                }
                Invoke-WintainiumDownload -DownloadRequest $Request -DownloadRoot $Root -HttpClient $Client
            }

            $result.Status | Should -Be 'Downloaded'
            $result.BytesWritten | Should -Be 4
            [Convert]::ToBase64String([IO.File]::ReadAllBytes($result.DestinationPath)) | Should -Be ([Convert]::ToBase64String($payload))
            $handler.RequestedUris.Count | Should -Be 3
            ([Uri]$handler.RequestedUris[1]).Host | Should -Be 'downloads.sourceforge.net'
            ([Uri]$handler.RequestedUris[2]).Host | Should -Be 'gigenet.dl.sourceforge.net'
            $result.AcquisitionEvidence.RedirectChain | Should -Contain 'https://gigenet.dl.sourceforge.net/project/example/app.exe'
        }
        finally {
            $client.Dispose()
            $landingResponse.Dispose()
            $mirrorRedirect.Dispose()
            $binaryResponse.Dispose()
        }
    }

    It 'rejects a SourceForge mirror URL whose filename differs from the selected artifact' {
        $landingHtml = '<!doctype html><html><body>url=https://downloads.sourceforge.net/project/example/other.exe?ts=opaque&amp;use_mirror=gigenet</body></html>'
        $landingResponse = [System.Net.Http.HttpResponseMessage]::new([System.Net.HttpStatusCode]::OK)
        $landingResponse.Content = [System.Net.Http.StringContent]::new($landingHtml)
        $landingResponse.Content.Headers.ContentType = [System.Net.Http.Headers.MediaTypeHeaderValue]::Parse('text/html')
        $handler = [Wintainium.Tests.WorkflowSequenceHttpHandler]::new($landingResponse)
        $client = [System.Net.Http.HttpClient]::new($handler)
        $root = Join-Path $TestDrive 'sourceforge-rejected'
        $artifact = [pscustomobject]@{
            Uri='https://sourceforge.net/projects/example/files/app.exe/download'
            SourcePageUri='https://sourceforge.net/projects/example/files/'
            FileName='app.exe'
            Format='exe'
            Architecture='unknown'
            Hashes=@()
        }
        $manifest = [pscustomobject]@{
            Source=[pscustomobject]@{canonicalUri='https://sourceforge.net/projects/example/files/'}
            Artifact=[pscustomobject]@{
                acquisitionPolicy=[pscustomobject]@{mode='officialHttpsSourceAllowed';trustedRedirectHosts=@('dl.sourceforge.net')}
            }
        }
        $request = [pscustomobject]@{OperationId='sourceforge-mismatch-operation';SelectedArtifact=$artifact;Manifest=$manifest}

        try {
            $result = InModuleScope Wintainium.Core -Parameters @{Request=$request;Root=$root;Client=$client} {
                param($Request,$Root,$Client)
                Mock Resolve-WintainiumDownloadTarget {
                    [pscustomobject]@{
                        Uri=$Request.SelectedArtifact.Uri
                        DownloadRoot=$Root
                        FileName=$Request.SelectedArtifact.FileName
                        DestinationPath=Join-Path $Root $Request.SelectedArtifact.FileName
                    }
                }
                Invoke-WintainiumDownload -DownloadRequest $Request -DownloadRoot $Root -HttpClient $Client
            }
            $result.Status | Should -Be 'Failed'
            $result.FailureKind | Should -Be 'SourceForgeMirrorRejected'
            Test-Path -LiteralPath $result.DestinationPath | Should -BeFalse
            $handler.RequestedUris.Count | Should -Be 1
        }
        finally {
            $client.Dispose()
            $landingResponse.Dispose()
        }
    }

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
            $inspection.ResolvedArchitecture | Should -BeNullOrEmpty
        }
        finally {
            $client.Dispose()
            $response.Dispose()
        }
    }
}

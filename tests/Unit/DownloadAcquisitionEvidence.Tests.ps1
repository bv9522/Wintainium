$modulePath = Join-Path $PSScriptRoot '..\..\core\Wintainium.Core\Wintainium.Core.psd1'
Import-Module $modulePath -Force

if (-not ('Wintainium.Tests.Stage2AcquisitionHandler' -as [type])) {
    Add-Type -TypeDefinition @'
using System.Collections.Generic;
using System.Net.Http;
using System.Threading;
using System.Threading.Tasks;

namespace Wintainium.Tests
{
    public sealed class Stage2AcquisitionHandler : HttpMessageHandler
    {
        private readonly Queue<HttpResponseMessage> _responses;
        public List<string> RequestedUris { get; } = new List<string>();
        public Stage2AcquisitionHandler(params HttpResponseMessage[] responses)
        {
            _responses = new Queue<HttpResponseMessage>(responses);
        }
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellationToken)
        {
            RequestedUris.Add(request.RequestUri.AbsoluteUri);
            if (_responses.Count == 0)
                throw new System.InvalidOperationException("No test response remains.");
            return Task.FromResult(_responses.Dequeue());
        }
    }
}
'@
}

Describe 'Download acquisition evidence' {
    BeforeEach {
        $root = Join-Path $TestDrive ([guid]::NewGuid().ToString())
        $artifact = [pscustomobject]@{
            Uri='https://vendor.example/files/package.zip'
            FileName='package.zip'
            SourcePageUri='https://vendor.example/downloads'
            Hashes=@()
        }
        $manifest = [pscustomobject]@{
            Source=[pscustomobject]@{ canonicalUri='https://vendor.example/' }
            Artifact=[pscustomobject]@{
                acquisitionPolicy=[pscustomobject]@{ mode='officialHttpsSourceAllowed'; trustedRedirectHosts=@() }
            }
        }
        $request = [pscustomobject]@{ OperationId=''; SelectedArtifact=$artifact; Manifest=$manifest }
    }

    It 'records SHA-256 and provenance for reduced-assurance acquisition' {
        $bytes=[System.Text.Encoding]::UTF8.GetBytes('acquired test payload')
        $response=[System.Net.Http.HttpResponseMessage]::new([System.Net.HttpStatusCode]::OK)
        $response.Content=[System.Net.Http.ByteArrayContent]::new($bytes)
        $handler=[Wintainium.Tests.Stage2AcquisitionHandler]::new($response)
        $client=[System.Net.Http.HttpClient]::new($handler)
        try {
            $result=InModuleScope Wintainium.Core -Parameters @{ Request=$request;Root=$root;Client=$client } {
                param($Request,$Root,$Client)
                Mock Resolve-WintainiumDownloadTarget {
                    [pscustomobject]@{ Uri=$Request.SelectedArtifact.Uri; DownloadRoot=$Root; FileName=$Request.SelectedArtifact.FileName; DestinationPath=Join-Path $Root $Request.SelectedArtifact.FileName; ArtifactDirectory=$Root }
                }
                Invoke-WintainiumDownload -DownloadRequest $Request -DownloadRoot $Root -HttpClient $Client
            }
            $result.Status | Should -Be 'Downloaded'
            $evidence=$result.AcquisitionEvidence
            $evidence.Policy.Decision | Should -Be 'SourceTrustedAcquisition'
            $evidence.Policy.AssuranceLevel | Should -Be 'OfficialHttpsSourceReducedAssurance'
            $evidence.LocalHashMeaning | Should -Be 'LocalIntegrityOnly'
            $evidence.LocalSha256 | Should -Be (Get-FileHash -LiteralPath $result.DestinationPath -Algorithm SHA256).Hash
            $evidence.OriginalUri | Should -Be 'https://vendor.example/files/package.zip'
            $evidence.RedirectChain | Should -HaveCount 1
            $evidence.FinalUri | Should -Be 'https://vendor.example/files/package.zip'
            $evidence.PayloadValidation | Should -Be 'BasicHtmlAndEmptyPayloadChecksPassed'
        } finally { $client.Dispose(); $response.Dispose() }
    }

    It 'records a redirect chain and checks each redirect against policy' {
        $redirect=[System.Net.Http.HttpResponseMessage]::new([System.Net.HttpStatusCode]::Found)
        $redirect.Headers.Location=[Uri]'https://cdn.vendor.example/package.zip'
        $final=[System.Net.Http.HttpResponseMessage]::new([System.Net.HttpStatusCode]::OK)
        $final.Content=[System.Net.Http.ByteArrayContent]::new([System.Text.Encoding]::UTF8.GetBytes('redirect payload'))
        $handler=[Wintainium.Tests.Stage2AcquisitionHandler]::new($redirect,$final)
        $client=[System.Net.Http.HttpClient]::new($handler)
        try {
            $result=InModuleScope Wintainium.Core -Parameters @{ Request=$request;Root=$root;Client=$client } {
                param($Request,$Root,$Client)
                Mock Resolve-WintainiumDownloadTarget {
                    [pscustomobject]@{ Uri=$Request.SelectedArtifact.Uri; DownloadRoot=$Root; FileName=$Request.SelectedArtifact.FileName; DestinationPath=Join-Path $Root $Request.SelectedArtifact.FileName; ArtifactDirectory=$Root }
                }
                Invoke-WintainiumDownload -DownloadRequest $Request -DownloadRoot $Root -HttpClient $Client
            }
            $result.Status | Should -Be 'Downloaded'
            $result.AcquisitionEvidence.RedirectChain | Should -HaveCount 2
            $result.AcquisitionEvidence.RedirectChain[1] | Should -Be 'https://cdn.vendor.example/package.zip'
            $result.AcquisitionEvidence.FinalUri | Should -Be 'https://cdn.vendor.example/package.zip'
        } finally { $client.Dispose(); $redirect.Dispose(); $final.Dispose() }
    }

    It 'rejects an untrusted redirect before requesting the destination' {
        $redirect=[System.Net.Http.HttpResponseMessage]::new([System.Net.HttpStatusCode]::Found)
        $redirect.Headers.Location=[Uri]'https://untrusted.example/package.zip'
        $handler=[Wintainium.Tests.Stage2AcquisitionHandler]::new($redirect)
        $client=[System.Net.Http.HttpClient]::new($handler)
        try {
            $result=InModuleScope Wintainium.Core -Parameters @{ Request=$request;Root=$root;Client=$client } {
                param($Request,$Root,$Client)
                Mock Resolve-WintainiumDownloadTarget {
                    [pscustomobject]@{ Uri=$Request.SelectedArtifact.Uri; DownloadRoot=$Root; FileName=$Request.SelectedArtifact.FileName; DestinationPath=Join-Path $Root $Request.SelectedArtifact.FileName; ArtifactDirectory=$Root }
                }
                Invoke-WintainiumDownload -DownloadRequest $Request -DownloadRoot $Root -HttpClient $Client
            }
            $result.Status | Should -Be 'Failed'
            $result.FailureKind | Should -Be 'RedirectRejected'
            $result.AcquisitionEvidence.RedirectChain | Should -HaveCount 2
            $result.AcquisitionEvidence.RedirectChain[1] | Should -Be 'https://untrusted.example/package.zip'
            $result.AcquisitionEvidence.RedirectChainComplete | Should -BeFalse
            $handler.RequestedUris | Should -HaveCount 1
            Test-Path -LiteralPath $result.DestinationPath | Should -BeFalse
        } finally { $client.Dispose(); $redirect.Dispose() }
    }

    It 'rejects HTML package responses without publishing the file' {
        $response=[System.Net.Http.HttpResponseMessage]::new([System.Net.HttpStatusCode]::OK)
        $response.Content=[System.Net.Http.StringContent]::new('<!doctype html><html><body>download error</body></html>')
        $response.Content.Headers.ContentType.MediaType='text/html'
        $handler=[Wintainium.Tests.Stage2AcquisitionHandler]::new($response)
        $client=[System.Net.Http.HttpClient]::new($handler)
        try {
            $result=InModuleScope Wintainium.Core -Parameters @{ Request=$request;Root=$root;Client=$client } {
                param($Request,$Root,$Client)
                Mock Resolve-WintainiumDownloadTarget {
                    [pscustomobject]@{ Uri=$Request.SelectedArtifact.Uri; DownloadRoot=$Root; FileName=$Request.SelectedArtifact.FileName; DestinationPath=Join-Path $Root $Request.SelectedArtifact.FileName; ArtifactDirectory=$Root }
                }
                Invoke-WintainiumDownload -DownloadRequest $Request -DownloadRoot $Root -HttpClient $Client
            }
            $result.Status | Should -Be 'Failed'
            $result.FailureKind | Should -Be 'UnexpectedContentType'
            Test-Path -LiteralPath $result.DestinationPath | Should -BeFalse
        } finally { $client.Dispose(); $response.Dispose() }
    }
    It 'rejects an empty package payload before publication' {
        $response=[System.Net.Http.HttpResponseMessage]::new([System.Net.HttpStatusCode]::OK)
        $response.Content=[System.Net.Http.ByteArrayContent]::new([byte[]]@())
        $response.Content.Headers.ContentType=[System.Net.Http.Headers.MediaTypeHeaderValue]::Parse('application/octet-stream')
        $handler=[Wintainium.Tests.Stage2AcquisitionHandler]::new($response)
        $client=[System.Net.Http.HttpClient]::new($handler)
        try {
            $result=InModuleScope Wintainium.Core -Parameters @{ Request=$request;Root=$root;Client=$client } {
                param($Request,$Root,$Client)
                Mock Resolve-WintainiumDownloadTarget {
                    [pscustomobject]@{ Uri=$Request.SelectedArtifact.Uri; DownloadRoot=$Root; FileName=$Request.SelectedArtifact.FileName; DestinationPath=Join-Path $Root $Request.SelectedArtifact.FileName; ArtifactDirectory=$Root }
                }
                Invoke-WintainiumDownload -DownloadRequest $Request -DownloadRoot $Root -HttpClient $Client
            }
            $result.Status | Should -Be 'Failed'
            $result.FailureKind | Should -Be 'InvalidArtifactPayload'
            Test-Path -LiteralPath $result.DestinationPath | Should -BeFalse
        } finally { $client.Dispose(); $response.Dispose() }
    }


    It 'rejects text content served for an MSIX package' {
        $artifact.FileName='package.msix'
        $response=[System.Net.Http.HttpResponseMessage]::new([System.Net.HttpStatusCode]::OK)
        $response.Content=[System.Net.Http.StringContent]::new('not a package')
        $response.Content.Headers.ContentType.MediaType='text/plain'
        $handler=[Wintainium.Tests.Stage2AcquisitionHandler]::new($response)
        $client=[System.Net.Http.HttpClient]::new($handler)
        try {
            $result=InModuleScope Wintainium.Core -Parameters @{ Request=$request;Root=$root;Client=$client } {
                param($Request,$Root,$Client)
                Mock Resolve-WintainiumDownloadTarget {
                    [pscustomobject]@{ Uri=$Request.SelectedArtifact.Uri; DownloadRoot=$Root; FileName=$Request.SelectedArtifact.FileName; DestinationPath=Join-Path $Root $Request.SelectedArtifact.FileName; ArtifactDirectory=$Root }
                }
                Invoke-WintainiumDownload -DownloadRequest $Request -DownloadRoot $Root -HttpClient $Client
            }
            $result.Status | Should -Be 'Failed'
            $result.FailureKind | Should -Be 'UnexpectedContentType'
            Test-Path -LiteralPath $result.DestinationPath | Should -BeFalse
        } finally { $client.Dispose(); $response.Dispose() }
    }


}

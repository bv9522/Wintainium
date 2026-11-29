function Test-WintainiumHtmlArtifactPayload {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path)

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $false }
    $buffer = [byte[]]::new(1024)
    $stream = $null
    try {
        $stream = [System.IO.File]::OpenRead($Path)
        $read = $stream.Read($buffer, 0, $buffer.Length)
        if ($read -le 0) { return $false }
        $prefix = [System.Text.Encoding]::UTF8.GetString($buffer, 0, $read)
        $prefix = $prefix.TrimStart([char]0xFEFF, [char]0x20, [char]0x09, [char]0x0D, [char]0x0A)
        return $prefix -match '(?i)^(?:<!doctype\s+html\b|<html\b|<head\b|<body\b)'
    }
    catch { return $false }
    finally { if ($null -ne $stream) { $stream.Dispose() } }
}

function Invoke-WintainiumDownload {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [psobject]$DownloadRequest,
        [Parameter(Mandatory)]
        [string]$DownloadRoot,
        [Parameter()]
        [System.Net.Http.HttpClient]$HttpClient,
        [Parameter()]
        [System.Threading.CancellationToken]$CancellationToken = [System.Threading.CancellationToken]::None
    )

    $target = Resolve-WintainiumDownloadTarget -DownloadRequest $DownloadRequest -DownloadRoot $DownloadRoot
    $root = $target.DownloadRoot
    $artifactDirectory = if ($target.PSObject.Properties['ArtifactDirectory']) { [string]$target.ArtifactDirectory } else { $root }
    $operationId = if ($DownloadRequest.PSObject.Properties['OperationId']) { [string]$DownloadRequest.OperationId } else { $null }
    $manifest = if ($DownloadRequest.PSObject.Properties['Manifest']) { $DownloadRequest.Manifest } else { $null }
    $initialPolicy = Resolve-WintainiumArtifactAcquisitionPolicy -Manifest $manifest -SelectedArtifact $DownloadRequest.SelectedArtifact -FinalUri $target.Uri
    if (-not $initialPolicy.Allowed) { return [pscustomobject][ordered]@{ OperationId=$operationId; Status='Failed'; FailureKind='AcquisitionPolicyDenied'; Uri=$target.Uri; FileName=$target.FileName; ArtifactDirectory=$artifactDirectory; DestinationPath=$target.DestinationPath; BytesWritten=0; Retryable=$false; ErrorMessage=$initialPolicy.Reason; AcquisitionEvidence=[pscustomobject][ordered]@{ OriginalUri=([Uri]$target.Uri).GetLeftPart([UriPartial]::Path); RedirectChain=@(); RedirectChainComplete=$true; FinalUri=$null; ContentType=$null; PayloadValidation='NotAttempted'; LocalSha256=$null; LocalHashMeaning='LocalIntegrityOnly'; Policy=$initialPolicy } } }
    [System.IO.Directory]::CreateDirectory($artifactDirectory) | Out-Null
    if (Test-Path -LiteralPath $target.DestinationPath) {
        return [pscustomobject][ordered]@{ OperationId=$operationId; Status='Failed'; FailureKind='DestinationExists'; Uri=$target.Uri; FileName=$target.FileName; ArtifactDirectory=$artifactDirectory; DestinationPath=$target.DestinationPath; BytesWritten=0; Retryable=$false; ErrorMessage='The destination file already exists.' }
    }
    $temporaryPath = Join-Path $artifactDirectory ([System.IO.Path]::GetRandomFileName())
    $ownsClient = $null -eq $HttpClient
    $requestMessage = $null
    if ($ownsClient) { $handler=[System.Net.Http.HttpClientHandler]::new();$handler.AllowAutoRedirect=$false;[void]($HttpClient = [System.Net.Http.HttpClient]::new($handler)) }
    try {
        $redirectChain=[System.Collections.Generic.List[string]]::new()
        $currentUri=[Uri]$target.Uri
        $redirectChain.Add($currentUri.AbsoluteUri)
        $response=$null
        for($redirectIndex=0;$redirectIndex -le 5;$redirectIndex++){
            $requestMessage=[System.Net.Http.HttpRequestMessage]::new([System.Net.Http.HttpMethod]::Get,$currentUri)
            if($target.PSObject.Properties['ReferrerUri'] -and -not [string]::IsNullOrWhiteSpace([string]$target.ReferrerUri)){$referrer=$null;if([System.Uri]::TryCreate([string]$target.ReferrerUri,[System.UriKind]::Absolute,[ref]$referrer)-and $referrer.Scheme -eq 'https'){$requestMessage.Headers.Referrer=$referrer}}
            try{$response=$HttpClient.SendAsync($requestMessage,[System.Net.Http.HttpCompletionOption]::ResponseHeadersRead,$CancellationToken).GetAwaiter().GetResult()}
            catch [System.OperationCanceledException]{return [pscustomobject][ordered]@{OperationId=$operationId;Status='Failed';FailureKind='Cancelled';Uri=$target.Uri;FileName=$target.FileName;ArtifactDirectory=$artifactDirectory;DestinationPath=$target.DestinationPath;BytesWritten=0;Retryable=$false;ErrorMessage='The download was cancelled.'}}
            catch{return [pscustomobject][ordered]@{OperationId=$operationId;Status='Failed';FailureKind='Network';Uri=$target.Uri;FileName=$target.FileName;ArtifactDirectory=$artifactDirectory;DestinationPath=$target.DestinationPath;BytesWritten=0;Retryable=$true;ErrorMessage=$_.Exception.Message}}
            if($null -ne $response.RequestMessage -and $null -ne $response.RequestMessage.RequestUri -and -not $response.RequestMessage.RequestUri.Equals($currentUri)){
                $observedUri=$response.RequestMessage.RequestUri.GetLeftPart([UriPartial]::Path)
                $response.Dispose();$requestMessage.Dispose()
                return [pscustomobject][ordered]@{OperationId=$operationId;Status='Failed';FailureKind='RedirectRejected';Uri=$target.Uri;FileName=$target.FileName;ArtifactDirectory=$artifactDirectory;DestinationPath=$target.DestinationPath;BytesWritten=0;Retryable=$false;ErrorMessage="The supplied HTTP client followed an unobserved redirect to '$observedUri'. Automatic redirects must be disabled so Core can enforce acquisition policy."}
            }
            if([int]$response.StatusCode -notin @(301,302,303,307,308)){break}
            if($redirectIndex -ge 5 -or $null -eq $response.Headers.Location){$response.Dispose();$requestMessage.Dispose();return [pscustomobject]@{OperationId=$operationId;Status='Failed';FailureKind='RedirectRejected';Uri=$target.Uri;FileName=$target.FileName;ArtifactDirectory=$artifactDirectory;DestinationPath=$target.DestinationPath;BytesWritten=0;Retryable=$false;ErrorMessage='Redirect limit exceeded or redirect Location missing.'}}
            $next=$null
            if(-not [Uri]::TryCreate($currentUri,$response.Headers.Location,[ref]$next)-or $next.Scheme -ine 'https' -or $next.UserInfo -or $next.Fragment){$response.Dispose();$requestMessage.Dispose();return [pscustomobject]@{OperationId=$operationId;Status='Failed';FailureKind='RedirectRejected';Uri=$target.Uri;FileName=$target.FileName;ArtifactDirectory=$artifactDirectory;DestinationPath=$target.DestinationPath;BytesWritten=0;Retryable=$false;ErrorMessage='Redirect targets must be HTTPS URLs without credentials or fragments.'}}
            $redirectPolicy=Resolve-WintainiumArtifactAcquisitionPolicy -Manifest $manifest -SelectedArtifact $DownloadRequest.SelectedArtifact -FinalUri $next.AbsoluteUri
            if(-not $redirectPolicy.Allowed){$response.Dispose();$requestMessage.Dispose();$redirectEvidence=[pscustomobject][ordered]@{OriginalUri=([Uri]$target.Uri).GetLeftPart([UriPartial]::Path);RedirectChain=@((@($redirectChain|ForEach-Object{([Uri]$_).GetLeftPart([UriPartial]::Path)})+@($next.GetLeftPart([UriPartial]::Path))));RedirectChainComplete=$false;FinalUri=$null;ContentType=$null;PayloadValidation='NotAttempted';LocalSha256=$null;LocalHashMeaning='LocalIntegrityOnly';Policy=$redirectPolicy};return [pscustomobject]@{OperationId=$operationId;Status='Failed';FailureKind='RedirectRejected';Uri=$target.Uri;FileName=$target.FileName;ArtifactDirectory=$artifactDirectory;DestinationPath=$target.DestinationPath;BytesWritten=0;Retryable=$false;ErrorMessage=$redirectPolicy.Reason;AcquisitionEvidence=$redirectEvidence}}
            $response.Dispose();$requestMessage.Dispose();$requestMessage=$null;$currentUri=$next;$redirectChain.Add($currentUri.AbsoluteUri)
        }
        $finalUri=$currentUri.GetLeftPart([UriPartial]::Path)
        $finalPolicy=Resolve-WintainiumArtifactAcquisitionPolicy -Manifest $manifest -SelectedArtifact $DownloadRequest.SelectedArtifact -FinalUri $currentUri.AbsoluteUri
        if(-not $finalPolicy.Allowed){$response.Dispose();return [pscustomobject]@{OperationId=$operationId;Status='Failed';FailureKind='AcquisitionPolicyDenied';Uri=$target.Uri;FileName=$target.FileName;ArtifactDirectory=$artifactDirectory;DestinationPath=$target.DestinationPath;BytesWritten=0;Retryable=$false;ErrorMessage=$finalPolicy.Reason}}
        try {
            if (-not $response.IsSuccessStatusCode) {
                $retryable = [int]$response.StatusCode -ge 500 -or [int]$response.StatusCode -eq 408 -or [int]$response.StatusCode -eq 429
                return [pscustomobject][ordered]@{ OperationId=$operationId; Status='Failed'; FailureKind='Http'; Uri=$target.Uri; FileName=$target.FileName; ArtifactDirectory=$artifactDirectory; DestinationPath=$target.DestinationPath; BytesWritten=0; Retryable=$retryable; ErrorMessage="HTTP status $([int]$response.StatusCode) ($($response.ReasonPhrase))." }
            }
            $contentType = $null
            if ($null -ne $response.Content -and $null -ne $response.Content.Headers.ContentType) {
                $contentType = [string]$response.Content.Headers.ContentType.MediaType
            }
            $isPackageArtifact = [System.IO.Path]::GetExtension([string]$target.FileName).ToLowerInvariant() -in @('.exe', '.msi', '.msix', '.zip')

            # SourceForge's /download endpoint can return an HTML landing page
            # containing a short-lived, tokenized downloads.sourceforge.net URL.
            # Resolve only that known handoff, bind it to the requested filename,
            # and then continue through the normal HTTPS redirect-policy checks.
            if ($isPackageArtifact -and $contentType -match '^(?i:text/html)' -and
                $currentUri.Host -ieq 'sourceforge.net' -and
                $currentUri.AbsolutePath -match '(?i)^/projects/[^/]+/files/.+/download/?$') {
                $landingLength = if ($null -ne $response.Content.Headers.ContentLength) { [long]$response.Content.Headers.ContentLength } else { $null }
                if ($null -ne $landingLength -and $landingLength -gt 1048576) {
                    $response.Dispose(); return [pscustomobject][ordered]@{ OperationId=$operationId; Status='Failed'; FailureKind='SourceForgeLandingPageTooLarge'; Uri=$target.Uri; FileName=$target.FileName; ArtifactDirectory=$artifactDirectory; DestinationPath=$target.DestinationPath; BytesWritten=0; Retryable=$false; ErrorMessage='The SourceForge download landing page exceeded the 1 MiB resolution limit.' }
                }
                $landingStream = $null
                $landingMemory = $null
                $landingReadFailed = $false
                $landingTooLarge = $false
                try {
                    $landingStream = $response.Content.ReadAsStreamAsync().GetAwaiter().GetResult()
                    $landingMemory = [System.IO.MemoryStream]::new()
                    $landingBuffer = [byte[]]::new(8192)
                    while ($true) {
                        $remaining = [int](1048577 - $landingMemory.Length)
                        if ($remaining -le 0) { $landingTooLarge = $true; break }
                        $read = $landingStream.Read($landingBuffer,0,[Math]::Min($landingBuffer.Length,$remaining))
                        if ($read -le 0) { break }
                        $landingMemory.Write($landingBuffer,0,$read)
                    }
                    if ($landingMemory.Length -gt 1048576) { $landingTooLarge = $true }
                    if (-not $landingTooLarge) { $landingHtml = [System.Text.Encoding]::UTF8.GetString($landingMemory.ToArray()) }
                } catch { $landingReadFailed = $true }
                finally {
                    if ($null -ne $landingMemory) { $landingMemory.Dispose() }
                    if ($null -ne $landingStream) { $landingStream.Dispose() }
                }
                if ($landingReadFailed) {
                    $response.Dispose(); return [pscustomobject][ordered]@{ OperationId=$operationId; Status='Failed'; FailureKind='SourceForgeLandingPageReadFailed'; Uri=$target.Uri; FileName=$target.FileName; ArtifactDirectory=$artifactDirectory; DestinationPath=$target.DestinationPath; BytesWritten=0; Retryable=$false; ErrorMessage='The SourceForge download landing page could not be read.' }
                }
                if ($landingTooLarge) {
                    $response.Dispose(); return [pscustomobject][ordered]@{ OperationId=$operationId; Status='Failed'; FailureKind='SourceForgeLandingPageTooLarge'; Uri=$target.Uri; FileName=$target.FileName; ArtifactDirectory=$artifactDirectory; DestinationPath=$target.DestinationPath; BytesWritten=0; Retryable=$false; ErrorMessage='The SourceForge download landing page exceeded the 1 MiB resolution limit.' }
                }
                $mirrorMatch = [regex]::Match($landingHtml, '(?is)\burl\s*=\s*(https?://downloads\.sourceforge\.net/[^"''\s<]+)')
                if (-not $mirrorMatch.Success) {
                    $response.Dispose(); return [pscustomobject][ordered]@{ OperationId=$operationId; Status='Failed'; FailureKind='SourceForgeMirrorNotFound'; Uri=$target.Uri; FileName=$target.FileName; ArtifactDirectory=$artifactDirectory; DestinationPath=$target.DestinationPath; BytesWritten=0; Retryable=$false; ErrorMessage='The SourceForge landing page did not expose a supported direct mirror URL.' }
                }
                $mirrorText = [System.Net.WebUtility]::HtmlDecode($mirrorMatch.Groups[1].Value)
                $mirrorUri = $null
                if (-not [Uri]::TryCreate($mirrorText,[UriKind]::Absolute,[ref]$mirrorUri) -or
                    $mirrorUri.Scheme -ine 'https' -or $mirrorUri.Host -ine 'downloads.sourceforge.net' -or
                    $mirrorUri.UserInfo -or $mirrorUri.Fragment -or
                    [Uri]::UnescapeDataString([IO.Path]::GetFileName($mirrorUri.AbsolutePath)) -ine [string]$target.FileName) {
                    $response.Dispose(); return [pscustomobject][ordered]@{ OperationId=$operationId; Status='Failed'; FailureKind='SourceForgeMirrorRejected'; Uri=$target.Uri; FileName=$target.FileName; ArtifactDirectory=$artifactDirectory; DestinationPath=$target.DestinationPath; BytesWritten=0; Retryable=$false; ErrorMessage='The SourceForge mirror URL did not match the requested HTTPS artifact identity.' }
                }
                $mirrorPolicy = Resolve-WintainiumArtifactAcquisitionPolicy -Manifest $manifest -SelectedArtifact $DownloadRequest.SelectedArtifact -FinalUri $mirrorUri.AbsoluteUri
                if (-not $mirrorPolicy.Allowed) {
                    $response.Dispose(); return [pscustomobject][ordered]@{ OperationId=$operationId; Status='Failed'; FailureKind='RedirectRejected'; Uri=$target.Uri; FileName=$target.FileName; ArtifactDirectory=$artifactDirectory; DestinationPath=$target.DestinationPath; BytesWritten=0; Retryable=$false; ErrorMessage=$mirrorPolicy.Reason }
                }
                $response.Dispose()
                $requestMessage.Dispose()
                $requestMessage = $null
                $currentUri = $mirrorUri
                $redirectChain.Add($currentUri.AbsoluteUri)
                continue
            }

            $unexpectedTextContentType = $contentType -match '^(?i:text/|application/(?:json|[^;]+\+json|xml|[^;]+\+xml|pdf|javascript|x-www-form-urlencoded))'
            if ($isPackageArtifact -and $unexpectedTextContentType) {
                return [pscustomobject][ordered]@{ OperationId=$operationId; Status='Failed'; FailureKind='UnexpectedContentType'; Uri=$target.Uri; FileName=$target.FileName; ArtifactDirectory=$artifactDirectory; DestinationPath=$target.DestinationPath; BytesWritten=0; Retryable=$false; ErrorMessage="The server returned a non-package content type ('$contentType') instead of the requested package. Final URL: '$finalUri'. The response was not saved as an artifact." }
            }
            try {
                [void]($stream = $response.Content.ReadAsStreamAsync($CancellationToken).GetAwaiter().GetResult())
                try {
                    [void]($fileStream = [System.IO.File]::Open($temporaryPath, [System.IO.FileMode]::CreateNew, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None))
                    try { [void]$stream.CopyToAsync($fileStream, $CancellationToken).GetAwaiter().GetResult() }
                    finally { [void]$fileStream.Dispose() }
                } finally { [void]$stream.Dispose() }
            }
            catch [System.OperationCanceledException] { return [pscustomobject][ordered]@{ OperationId=$operationId; Status='Failed'; FailureKind='Cancelled'; Uri=$target.Uri; FileName=$target.FileName; DestinationPath=$target.DestinationPath; BytesWritten=if (Test-Path -LiteralPath $temporaryPath) { [System.IO.FileInfo]::new($temporaryPath).Length } else { 0 }; Retryable=$false; ErrorMessage='The download was cancelled.' } }
            catch { return [pscustomobject][ordered]@{ OperationId=$operationId; Status='Failed'; FailureKind='Transfer'; Uri=$target.Uri; FileName=$target.FileName; ArtifactDirectory=$artifactDirectory; DestinationPath=$target.DestinationPath; BytesWritten=if (Test-Path -LiteralPath $temporaryPath) { [System.IO.FileInfo]::new($temporaryPath).Length } else { 0 }; Retryable=$true; ErrorMessage=$_.Exception.Message } }
        } finally { [void]$response.Dispose() }
        $isPackageArtifact = [System.IO.Path]::GetExtension([string]$target.FileName).ToLowerInvariant() -in @('.exe', '.msi', '.msix', '.zip')
        if ($isPackageArtifact) {
            $bytesWritten = [System.IO.FileInfo]::new($temporaryPath).Length
            if ($bytesWritten -eq 0) {
                return [pscustomobject][ordered]@{ OperationId=$operationId; Status='Failed'; FailureKind='InvalidArtifactPayload'; Uri=$target.Uri; FileName=$target.FileName; ArtifactDirectory=$artifactDirectory; DestinationPath=$target.DestinationPath; BytesWritten=0; Retryable=$false; ErrorMessage="The server returned an empty package payload. Final URL: '$finalUri'. The response was not published as an artifact." }
            }
            if (Test-WintainiumHtmlArtifactPayload -Path $temporaryPath) {
                return [pscustomobject][ordered]@{ OperationId=$operationId; Status='Failed'; FailureKind='InvalidArtifactPayload'; Uri=$target.Uri; FileName=$target.FileName; ArtifactDirectory=$artifactDirectory; DestinationPath=$target.DestinationPath; BytesWritten=$bytesWritten; Retryable=$false; ErrorMessage="The downloaded bytes are an HTML document, not a package. Final URL: '$finalUri'. The response was not published as an artifact." }
            }
        }
        try{$localSha256=(Get-FileHash -LiteralPath $temporaryPath -Algorithm SHA256 -ErrorAction Stop).Hash.ToUpperInvariant()}
        catch{return [pscustomobject][ordered]@{OperationId=$operationId;Status='Failed';FailureKind='IntegrityCalculationFailed';Uri=$target.Uri;FileName=$target.FileName;ArtifactDirectory=$artifactDirectory;DestinationPath=$target.DestinationPath;BytesWritten=[System.IO.FileInfo]::new($temporaryPath).Length;Retryable=$false;ErrorMessage="Local SHA-256 calculation failed: $($_.Exception.Message)"}}
        try { [void][System.IO.File]::Move($temporaryPath, $target.DestinationPath) }
        catch {
            if (Test-Path -LiteralPath $target.DestinationPath) { return [pscustomobject][ordered]@{ OperationId=$operationId; Status='Failed'; FailureKind='DestinationExists'; Uri=$target.Uri; FileName=$target.FileName; DestinationPath=$target.DestinationPath; BytesWritten=0; Retryable=$false; ErrorMessage='The destination file already exists.' } }
            return [pscustomobject][ordered]@{ OperationId=$operationId; Status='Failed'; FailureKind='DestinationWrite'; Uri=$target.Uri; FileName=$target.FileName; DestinationPath=$target.DestinationPath; BytesWritten=0; Retryable=$true; ErrorMessage=$_.Exception.Message }
        }
        $evidence=[pscustomobject][ordered]@{OriginalUri=([Uri]$target.Uri).GetLeftPart([UriPartial]::Path);RedirectChain=@($redirectChain|ForEach-Object{([Uri]$_).GetLeftPart([UriPartial]::Path)});RedirectChainComplete=$true;FinalUri=$finalUri;ContentType=$contentType;PayloadValidation=if($isPackageArtifact){'BasicHtmlAndEmptyPayloadChecksPassed'}else{'NotApplicable'};LocalSha256=$localSha256;LocalHashMeaning='LocalIntegrityOnly';Policy=$finalPolicy}
        return [pscustomobject][ordered]@{OperationId=$operationId;Status='Downloaded';FailureKind=$null;Uri=$target.Uri;FileName=$target.FileName;ArtifactDirectory=$artifactDirectory;DestinationPath=$target.DestinationPath;BytesWritten=[System.IO.FileInfo]::new($target.DestinationPath).Length;Retryable=$false;ErrorMessage=$null;AcquisitionEvidence=$evidence}
    }
    finally {
        if (Test-Path -LiteralPath $temporaryPath) { [void](Remove-Item -LiteralPath $temporaryPath -Force -ErrorAction SilentlyContinue) }
        if ($null -ne $requestMessage) { [void]$requestMessage.Dispose() }
        if ($ownsClient) { [void]$HttpClient.Dispose() }
    }
}
BeforeAll {
    $script:testRoot = Split-Path -Path (Split-Path -Path $PSScriptRoot -Parent) -Parent
    $script:providerPath = Join-Path -Path $script:testRoot -ChildPath 'plugins/Wintainium.provider.official-download-page/Wintainium.provider.official-download-page.psm1'
    Import-Module $script:providerPath -Force
}

Describe 'Official download page verification evidence discovery' {
    It 'enriches a GitHub-hosted artifact linked from an official page with the exact GitHub asset SHA256 digest' {
        Mock -ModuleName Wintainium.provider.official-download-page Invoke-WebRequest {
            [pscustomobject]@{
                Content = '<h2>Download 7-Zip 26.03 (2026-09-03)</h2><a href="https://github.com/ip7z/7zip/releases/download/26.03/7z2603-x64.exe">Download</a>'
            }
        }

        Mock -ModuleName Wintainium.provider.official-download-page Invoke-RestMethod {
            [pscustomobject]@{
                tag_name = '26.03'
                assets = @(
                    [pscustomobject]@{
                        browser_download_url = 'https://github.com/ip7z/7zip/releases/download/26.03/7z2603-x64.exe'
                        digest = 'sha256:0859c524b8a63551848f0c246abddcb1d0b7b656b0fbfe879f8d85e61a9e6edd'
                    }
                )
            }
        }

        $result = Invoke-WintainiumProvider -Request ([pscustomobject]@{
            OperationId = [guid]::NewGuid().ToString()
            Settings = [pscustomobject]@{
                pageUri = 'https://www.7-zip.org/download.html'
            }
        })

        $result.IsSuccessful | Should -BeTrue
        $artifact = $result.Releases[0].Artifacts[0]
        $artifact.Uri | Should -Be 'https://github.com/ip7z/7zip/releases/download/26.03/7z2603-x64.exe'
        $artifact.Hashes.Count | Should -Be 1
        $artifact.Hashes[0].Algorithm | Should -Be 'SHA256'
        $artifact.Hashes[0].Value | Should -Be '0859C524B8A63551848F0C246ABDDCB1D0B7B656B0FBFE879F8D85E61A9E6EDD'
    }

    It 'does not invent verification evidence for non-GitHub artifacts' {
        Mock -ModuleName Wintainium.provider.official-download-page Invoke-WebRequest {
            [pscustomobject]@{
                Content = '<h2>Download App 1.0.0 (2026-09-03)</h2><a href="https://downloads.example.com/app-1.0.0.exe">Download</a>'
            }
        }

        $result = Invoke-WintainiumProvider -Request ([pscustomobject]@{
            OperationId = [guid]::NewGuid().ToString()
            Settings = [pscustomobject]@{
                pageUri = 'https://example.com/download.html'
            }
        })

        $result.IsSuccessful | Should -BeTrue
        $result.Releases[0].Artifacts[0].Hashes.Count | Should -Be 0
    }

    It 'captures official-page MD5 claims only when there is one checksum per artifact' {
        Mock -ModuleName Wintainium.provider.official-download-page Invoke-WebRequest {
            [pscustomobject]@{
                Content = @'
<h2>Release 11.50a</h2>
<p>Full setup / 6.37 MB / MD5 Checksum: CC180CA4A6204B1BAD8562C79C805F4B</p>
<p>Portable / 5.46 MB / MD5 Checksum: F9963A9DB7F1A826353F486C0E5216FC</p>
<a href="https://downloads.example.com/ac-11_50a.exe">Full setup</a>
<a href="https://downloads.example.com/ac-11_50a.zip">Portable</a>
'@
            }
        }

        $result = Invoke-WintainiumProvider -Request ([pscustomobject]@{
            OperationId = [guid]::NewGuid().ToString()
            Settings = [pscustomobject]@{
                pageUri = 'https://example.com/download/'
            }
        })

        $result.IsSuccessful | Should -BeTrue
        $artifacts = @($result.Releases[0].Artifacts)
        $artifacts.Count | Should -Be 2
        $artifacts[0].FileName | Should -Be 'ac-11_50a.exe'
        $artifacts[0].Hashes.Count | Should -Be 1
        $artifacts[0].Hashes[0].Algorithm | Should -Be 'MD5'
        $artifacts[0].Hashes[0].Value | Should -Be 'CC180CA4A6204B1BAD8562C79C805F4B'
        $artifacts[0].Hashes[0].Source | Should -Be 'OfficialDownloadPageChecksum'
        $artifacts[1].FileName | Should -Be 'ac-11_50a.zip'
        $artifacts[1].Hashes[0].Value | Should -Be 'F9963A9DB7F1A826353F486C0E5216FC'
    }

    It 'associates a single visible SHA256 checksum with the first artifact only when the claim precedes artifact links' {
        Mock -ModuleName Wintainium.provider.official-download-page Invoke-WebRequest {
            [pscustomobject]@{
                Content = @'
<h2>Download Core Temp 1.21</h2>
<p>Download SHA-256: FBF053DB5567D55D20F8D54B8930E95914FFD44073A62ED71AC9048C89D4ECB6</p>
<a href="https://downloads.example.com/Core-Temp-setup-v1.21.exe">Download Core Temp</a>
<a href="https://downloads.example.com/CoreTemp32.zip">32 Bit</a>
<a href="https://downloads.example.com/CoreTemp64.zip">64 Bit</a>
'@
            }
        }

        $result = Invoke-WintainiumProvider -Request ([pscustomobject]@{
            OperationId = [guid]::NewGuid().ToString()
            Settings = [pscustomobject]@{ pageUri = 'https://example.com/coretemp/' }
        })

        $result.IsSuccessful | Should -BeTrue
        $artifacts = @($result.Releases[0].Artifacts)
        $artifacts.Count | Should -Be 3
        $artifacts[0].FileName | Should -Be 'Core-Temp-setup-v1.21.exe'
        $artifacts[0].Hashes.Count | Should -Be 1
        $artifacts[0].Hashes[0].Algorithm | Should -Be 'SHA256'
        $artifacts[0].Hashes[0].Value | Should -Be 'FBF053DB5567D55D20F8D54B8930E95914FFD44073A62ED71AC9048C89D4ECB6'
        $artifacts[0].Hashes[0].Source | Should -Be 'OfficialDownloadPageChecksum'
        $artifacts[1].Hashes.Count | Should -Be 0
        $artifacts[2].Hashes.Count | Should -Be 0
    }

    It 'does not infer SHA256 associations from checksum order when multiple claims are visible' {
        Mock -ModuleName Wintainium.provider.official-download-page Invoke-WebRequest {
            [pscustomobject]@{
                Content = @'
<h2>Download App 1.0.0</h2>
<p>SHA-256: FBF053DB5567D55D20F8D54B8930E95914FFD44073A62ED71AC9048C89D4ECB6</p>
<p>SHA-256: 0859C524B8A63551848F0C246ABDDCB1D0B7B656B0FBFE879F8D85E61A9E6EDD</p>
<a href="https://downloads.example.com/app.exe">Installer</a>
<a href="https://downloads.example.com/app.zip">Portable</a>
'@
            }
        }

        $result = Invoke-WintainiumProvider -Request ([pscustomobject]@{
            OperationId = [guid]::NewGuid().ToString()
            Settings = [pscustomobject]@{ pageUri = 'https://example.com/download/' }
        })

        $result.IsSuccessful | Should -BeTrue
        @($result.Releases[0].Artifacts).Count | Should -Be 2
        @($result.Releases[0].Artifacts)[0].Hashes.Count | Should -Be 0
        @($result.Releases[0].Artifacts)[1].Hashes.Count | Should -Be 0
    }

    It 'associates SHA256 checksums with the matching filenames in a checksum table' {
        Mock -ModuleName Wintainium.provider.official-download-page Invoke-WebRequest {
            [pscustomobject]@{
                Content = @'
<h2>App 1.0.0</h2>
<a href="https://downloads.example.com/app-setup.exe">Download</a>
<table>
<tr><th>File</th><th>SHA-256</th></tr>
<tr><td><a href="https://downloads.example.com/App32.zip">App32.zip</a></td><td>20BA206A058CCC098BF40F68833FEDA59463509D8F1984A36017A175C30B32AD</td></tr>
<tr><td><a href="https://downloads.example.com/App64.zip">App64.zip</a></td><td>407A5DFFBCAF43098200B7F6AE7875974CB7F1891B535837055DE09A1F3D154F</td></tr>
</table>
'@
            }
        }

        $result = Invoke-WintainiumProvider -Request ([pscustomobject]@{
            OperationId = [guid]::NewGuid().ToString()
            Settings = [pscustomobject]@{ pageUri = 'https://example.com/download/' }
        })

        $result.IsSuccessful | Should -BeTrue
        $artifacts = @($result.Releases[0].Artifacts)
        $artifacts.Count | Should -Be 3
        (@($artifacts[1].Hashes | Where-Object { $_.Algorithm -eq 'SHA256' })[0]).Value | Should -Be '20BA206A058CCC098BF40F68833FEDA59463509D8F1984A36017A175C30B32AD'
        (@($artifacts[2].Hashes | Where-Object { $_.Algorithm -eq 'SHA256' })[0]).Value | Should -Be '407A5DFFBCAF43098200B7F6AE7875974CB7F1891B535837055DE09A1F3D154F'
        @($artifacts[0].Hashes | Where-Object { $_.Algorithm -eq 'SHA256' }).Count | Should -Be 0
    }

    It 'does not guess the target artifact for a lone SHA256 checksum appearing after download links' {
        Mock -ModuleName Wintainium.provider.official-download-page Invoke-WebRequest {
            [pscustomobject]@{
                Content = @'
<h2>Download App 1.0.0</h2>
<a href="https://downloads.example.com/app.exe">Installer</a>
<a href="https://downloads.example.com/app.zip">Portable</a>
<p>SHA-256: FBF053DB5567D55D20F8D54B8930E95914FFD44073A62ED71AC9048C89D4ECB6</p>
'@
            }
        }

        $result = Invoke-WintainiumProvider -Request ([pscustomobject]@{
            OperationId = [guid]::NewGuid().ToString()
            Settings = [pscustomobject]@{ pageUri = 'https://example.com/download/' }
        })

        $result.IsSuccessful | Should -BeTrue
        @($result.Releases[0].Artifacts).Count | Should -Be 2
        @($result.Releases[0].Artifacts)[0].Hashes.Count | Should -Be 0
        @($result.Releases[0].Artifacts)[1].Hashes.Count | Should -Be 0
    }

    It 'does not guess MD5-to-artifact association when checksum and artifact counts differ' {
        Mock -ModuleName Wintainium.provider.official-download-page Invoke-WebRequest {
            [pscustomobject]@{
                Content = @'
<h2>Release 1.0.0</h2>
<p>MD5 Checksum: CC180CA4A6204B1BAD8562C79C805F4B</p>
<a href="https://downloads.example.com/app.exe">Download</a>
<a href="https://downloads.example.com/app.zip">Portable</a>
'@
            }
        }

        $result = Invoke-WintainiumProvider -Request ([pscustomobject]@{
            OperationId = [guid]::NewGuid().ToString()
            Settings = [pscustomobject]@{
                pageUri = 'https://example.com/download/'
            }
        })

        $result.IsSuccessful | Should -BeTrue
        @($result.Releases[0].Artifacts)[0].Hashes.Count | Should -Be 0
        @($result.Releases[0].Artifacts)[1].Hashes.Count | Should -Be 0
    }

    It 'associates a SHA256 checksum with its artifact when filename and digest share a paragraph after the link' {
        Mock -ModuleName Wintainium.provider.official-download-page Invoke-WebRequest {
            [pscustomobject]@{
                Content = @'
<h2>Release 3.2.6</h2>
<a href="https://downloads.example.com/setup-3.2.6.exe">Download</a>
<p>SHA256 hash sum for <code>setup-3.2.6.exe</code>: <code>9337cccbc01d4098ee7a3dab215b3afbe6ece99c5287c92441d6f12cf541ebca</code></p>
'@
            }
        }

        $result = Invoke-WintainiumProvider -Request ([pscustomobject]@{
            OperationId = [guid]::NewGuid().ToString()
            Settings = [pscustomobject]@{ pageUri = 'https://example.com/download/' }
        })

        $result.IsSuccessful | Should -BeTrue
        $artifact = $result.Releases[0].Artifacts[0]
        @($artifact.Hashes | Where-Object { $_.Algorithm -eq 'SHA256' }).Count | Should -Be 1
        $artifact.Hashes[0].Value | Should -Be '9337CCCBC01D4098EE7A3DAB215B3AFBE6ECE99C5287C92441D6F12CF541EBCA'
        $artifact.Hashes[0].Source | Should -Be 'OfficialDownloadPageChecksum'
    }


    It 'resolves a SHA256 checksum from the exact artifact endpoint after an unbound HTML sidecar is rejected' {
        $digest = 'ABCDEF0123456789ABCDEF0123456789ABCDEF0123456789ABCDEF0123456789'
        Mock -ModuleName Wintainium.provider.official-download-page Invoke-WebRequest {
            param($Method, $Uri)
            $content = if ($Uri -like '*.sha256') {
                '<html><body><p>SHA256: ' + $digest + '</p></body></html>'
            }
            elseif ($Uri -eq 'https://downloads.example.com/app-1.0.0.exe') {
                '<html><body><p>SHA256: ' + $digest + '</p><a href="https://mirror.example.net/releases/app-1.0.0.exe">Download mirror</a></body></html>'
            }
            else {
                '<h2>Release 1.0.0</h2><a href="https://downloads.example.com/app-1.0.0.exe">Download</a>'
            }
            [pscustomobject]@{
                Content = $content
                StatusCode = 200
                Headers = @{ 'Content-Type' = 'text/html; charset=UTF-8' }
                BaseResponse = [pscustomobject]@{ ResponseUri = [Uri]$Uri }
            }
        }

        Mock -ModuleName Wintainium.provider.official-download-page Get-OfficialDownloadPageBoundedHtmlResponse {
            param($Uri)
            [pscustomobject]@{ StatusCode=200; FinalUri=[Uri]$Uri; ContentType='text/html'; Content='<html><body><p>SHA256: ABCDEF0123456789ABCDEF0123456789ABCDEF0123456789ABCDEF0123456789</p><a href="https://mirror.example.net/releases/app-1.0.0.exe">Download mirror</a></body></html>'; IsContentTooLarge=$false; ErrorType=$null }
        }
        $result = Invoke-WintainiumProvider -Request ([pscustomobject]@{
            OperationId = [guid]::NewGuid().ToString()
            Settings = [pscustomobject]@{ pageUri = 'https://example.com/download/' }
        })

        $result.IsSuccessful | Should -BeTrue
        $artifact = $result.Releases[0].Artifacts[0]
        @($artifact.Hashes).Count | Should -Be 1
        $artifact.Hashes[0].Algorithm | Should -Be 'SHA256'
        $artifact.Hashes[0].Value | Should -Be $digest
        $artifact.Hashes[0].Source | Should -Be 'OfficialDownloadPageArtifactEndpointChecksum'
    }

    It 'rejects an artifact endpoint checksum when its HTML contains no matching download link' {
        $digest = 'ABCDEF0123456789ABCDEF0123456789ABCDEF0123456789ABCDEF0123456789'
        Mock -ModuleName Wintainium.provider.official-download-page Invoke-WebRequest {
            param($Method, $Uri)
            $content = if ($Uri -like '*.sha256') {
                '<html><body>SHA256: ' + $digest + '</body></html>'
            }
            elseif ($Uri -eq 'https://downloads.example.com/app-1.0.0.exe') {
                '<html><body>SHA256: ' + $digest + '<a href="https://mirror.example.net/other-file.exe">Download</a></body></html>'
            }
            else {
                '<h2>Release 1.0.0</h2><a href="https://downloads.example.com/app-1.0.0.exe">Download</a>'
            }
            [pscustomobject]@{
                Content = $content
                StatusCode = 200
                Headers = @{ 'Content-Type' = 'text/html; charset=UTF-8' }
                BaseResponse = [pscustomobject]@{ ResponseUri = [Uri]$Uri }
            }
        }

        Mock -ModuleName Wintainium.provider.official-download-page Get-OfficialDownloadPageBoundedHtmlResponse {
            param($Uri)
            [pscustomobject]@{ StatusCode=200; FinalUri=[Uri]$Uri; ContentType='text/html'; Content='<html><body>SHA256: ABCDEF0123456789ABCDEF0123456789ABCDEF0123456789ABCDEF0123456789<a href="https://mirror.example.net/other-file.exe">Download</a></body></html>'; IsContentTooLarge=$false; ErrorType=$null }
        }
        $result = Invoke-WintainiumProvider -Request ([pscustomobject]@{
            OperationId = [guid]::NewGuid().ToString()
            Settings = [pscustomobject]@{ pageUri = 'https://example.com/download/' }
        })

        $result.IsSuccessful | Should -BeTrue
        @($result.Releases[0].Artifacts[0].Hashes).Count | Should -Be 0
    }

    It 'rejects an artifact endpoint HTML page containing multiple SHA256 claims' {
        $digest1 = 'ABCDEF0123456789ABCDEF0123456789ABCDEF0123456789ABCDEF0123456789'
        $digest2 = '1234567890ABCDEF1234567890ABCDEF1234567890ABCDEF1234567890ABCDEF'
        Mock -ModuleName Wintainium.provider.official-download-page Invoke-WebRequest {
            param($Method, $Uri)
            $content = if ($Uri -like '*.sha256') {
                '<html><body>SHA256: ' + $digest1 + '</body></html>'
            }
            elseif ($Uri -eq 'https://downloads.example.com/app-1.0.0.exe') {
                '<html><body>SHA256: ' + $digest1 + '<p>SHA-256 checksum: ' + $digest2 + '</p><a href="https://mirror.example.net/app-1.0.0.exe">Download</a></body></html>'
            }
            else {
                '<h2>Release 1.0.0</h2><a href="https://downloads.example.com/app-1.0.0.exe">Download</a>'
            }
            [pscustomobject]@{
                Content = $content
                StatusCode = 200
                Headers = @{ 'Content-Type' = 'text/html; charset=UTF-8' }
                BaseResponse = [pscustomobject]@{ ResponseUri = [Uri]$Uri }
            }
        }

        Mock -ModuleName Wintainium.provider.official-download-page Get-OfficialDownloadPageBoundedHtmlResponse {
            param($Uri)
            [pscustomobject]@{ StatusCode=200; FinalUri=[Uri]$Uri; ContentType='text/html'; Content='<html><body>SHA256: ABCDEF0123456789ABCDEF0123456789ABCDEF0123456789ABCDEF0123456789<p>SHA-256 checksum: 1234567890ABCDEF1234567890ABCDEF1234567890ABCDEF1234567890ABCDEF</p><a href="https://mirror.example.net/app-1.0.0.exe">Download</a></body></html>'; IsContentTooLarge=$false; ErrorType=$null }
        }
        $result = Invoke-WintainiumProvider -Request ([pscustomobject]@{
            OperationId = [guid]::NewGuid().ToString()
            Settings = [pscustomobject]@{ pageUri = 'https://example.com/download/' }
        })

        $result.IsSuccessful | Should -BeTrue
        @($result.Releases[0].Artifacts[0].Hashes).Count | Should -Be 0
    }

    It 'rejects an artifact endpoint checksum page redirected to a different resource' {
        $digest = 'ABCDEF0123456789ABCDEF0123456789ABCDEF0123456789ABCDEF0123456789'
        Mock -ModuleName Wintainium.provider.official-download-page Invoke-WebRequest {
            param($Method, $Uri)
            $content = if ($Uri -like '*.sha256') {
                '<html><body>SHA256: ' + $digest + '</body></html>'
            }
            elseif ($Uri -eq 'https://downloads.example.com/app-1.0.0.exe') {
                '<html><body>SHA256: ' + $digest + '<a href="https://mirror.example.net/app-1.0.0.exe">Download</a></body></html>'
            }
            else {
                '<h2>Release 1.0.0</h2><a href="https://downloads.example.com/app-1.0.0.exe">Download</a>'
            }
            $finalUri = if ($Uri -eq 'https://downloads.example.com/app-1.0.0.exe') {
                [Uri]'https://downloads.example.com/landing/app-1.0.0.exe'
            } else { [Uri]$Uri }
            [pscustomobject]@{
                Content = $content
                StatusCode = 200
                Headers = @{ 'Content-Type' = 'text/html; charset=UTF-8' }
                BaseResponse = [pscustomobject]@{ ResponseUri = $finalUri }
            }
        }

        Mock -ModuleName Wintainium.provider.official-download-page Get-OfficialDownloadPageBoundedHtmlResponse {
            param($Uri)
            [pscustomobject]@{ StatusCode=200; FinalUri=[Uri]'https://downloads.example.com/landing/app-1.0.0.exe'; ContentType='text/html'; Content='<html><body>SHA256: ABCDEF0123456789ABCDEF0123456789ABCDEF0123456789ABCDEF0123456789<a href="https://mirror.example.net/app-1.0.0.exe">Download</a></body></html>'; IsContentTooLarge=$false; ErrorType=$null }
        }
        $result = Invoke-WintainiumProvider -Request ([pscustomobject]@{
            OperationId = [guid]::NewGuid().ToString()
            Settings = [pscustomobject]@{ pageUri = 'https://example.com/download/' }
        })

        $result.IsSuccessful | Should -BeTrue
        @($result.Releases[0].Artifacts[0].Hashes).Count | Should -Be 0
    }


    It 'keeps a valid adjacent sidecar as the preferred checksum evidence source' {
        $digest = 'ABCDEF0123456789ABCDEF0123456789ABCDEF0123456789ABCDEF0123456789'
        Mock -ModuleName Wintainium.provider.official-download-page Invoke-WebRequest {
            param($Method, $Uri)
            $content = if ($Uri -like '*.sha256') {
                $digest + '  app-1.0.0.exe'
            }
            else {
                '<h2>Release 1.0.0</h2><a href="https://downloads.example.com/app-1.0.0.exe">Download</a>'
            }
            $contentType = if ($Uri -like '*.sha256') { 'text/plain' } else { 'text/html; charset=UTF-8' }
            [pscustomobject]@{
                Content = $content
                StatusCode = 200
                Headers = @{ 'Content-Type' = $contentType }
                BaseResponse = [pscustomobject]@{ ResponseUri = [Uri]$Uri }
            }
        }
        Mock -ModuleName Wintainium.provider.official-download-page Get-OfficialDownloadPageBoundedHtmlResponse {
            throw 'Artifact endpoint fallback must not run after a valid sidecar resolves.'
        }

        $result = Invoke-WintainiumProvider -Request ([pscustomobject]@{
            OperationId = [guid]::NewGuid().ToString()
            Settings = [pscustomobject]@{ pageUri = 'https://example.com/download/' }
        })

        $result.IsSuccessful | Should -BeTrue
        $artifact = $result.Releases[0].Artifacts[0]
        $artifact.Hashes.Count | Should -Be 1
        $artifact.Hashes[0].Value | Should -Be $digest
        $artifact.Hashes[0].Source | Should -Be 'OfficialDownloadPageAdjacentChecksumSidecar'
    }

    It 'does not interpret a binary artifact response as an HTML checksum page' {
        $digest = 'ABCDEF0123456789ABCDEF0123456789ABCDEF0123456789ABCDEF0123456789'
        Mock -ModuleName Wintainium.provider.official-download-page Invoke-WebRequest {
            param($Method, $Uri)
            $content = if ($Uri -like '*.sha256') {
                '<html><body>SHA256: ' + $digest + '</body></html>'
            }
            else {
                '<h2>Release 1.0.0</h2><a href="https://downloads.example.com/app-1.0.0.exe">Download</a>'
            }
            [pscustomobject]@{
                Content = $content
                StatusCode = 200
                Headers = @{ 'Content-Type' = 'text/html; charset=UTF-8' }
                BaseResponse = [pscustomobject]@{ ResponseUri = [Uri]$Uri }
            }
        }
        Mock -ModuleName Wintainium.provider.official-download-page Get-OfficialDownloadPageBoundedHtmlResponse {
            param($Uri)
            [pscustomobject]@{ StatusCode=200; FinalUri=[Uri]$Uri; ContentType='application/octet-stream'; Content=$null; IsContentTooLarge=$false; ErrorType=$null }
        }

        $result = Invoke-WintainiumProvider -Request ([pscustomobject]@{
            OperationId = [guid]::NewGuid().ToString()
            Settings = [pscustomobject]@{ pageUri = 'https://example.com/download/' }
        })

        $result.IsSuccessful | Should -BeTrue
        @($result.Releases[0].Artifacts[0].Hashes).Count | Should -Be 0
    }



    It 'follows one exact HTTPS checksum link from an HTML sidecar landing page' {
        $digest = '2A9E62747A5E67BA80ACFAEB6924E1CEE0B128BDAC46E6D6D206EC1A2CE96CED'
        Mock -ModuleName Wintainium.provider.official-download-page Invoke-WebRequest {
            param($Method, $Uri)
            if ($Uri -eq 'https://example.com/download/') {
                $content = '<h2>VLC 3.0.24</h2><a href="https://downloads.example.com/vlc-3.0.24-win64.exe">Download</a>'
            }
            else {
                $content = '<html><body><p>Downloading VLC 3.0.24 for Windows 64 bits</p><a href="https://mirror.example.net/vlc-3.0.24-win64.exe.sha256">Display checksum</a></body></html>'
            }
            [pscustomobject]@{
                Content = $content
                StatusCode = 200
                Headers = @{ 'Content-Type' = 'text/html; charset=UTF-8' }
                BaseResponse = [pscustomobject]@{ ResponseUri = [Uri]$Uri }
            }
        }
        Mock -ModuleName Wintainium.provider.official-download-page Get-OfficialDownloadPageBoundedChecksumResponse {
            param($Uri)
            [pscustomobject]@{
                StatusCode = 200
                FinalUri = [Uri]'https://mirror.example.net/vlc-3.0.24-win64.exe.sha256'
                ContentType = 'application/octet-stream'
                Content = $digest + '  vlc-3.0.24-win64.exe'
                IsContentTooLarge = $false
                ErrorType = $null
            }
        }

        $result = Invoke-WintainiumProvider -Request ([pscustomobject]@{
            OperationId = [guid]::NewGuid().ToString()
            Settings = [pscustomobject]@{ pageUri = 'https://example.com/download/' }
        })

        $result.IsSuccessful | Should -BeTrue
        $artifact = $result.Releases[0].Artifacts[0]
        $artifact.Hashes.Count | Should -Be 1
        $artifact.Hashes[0].Algorithm | Should -Be 'SHA256'
        $artifact.Hashes[0].Value | Should -Be $digest
        $artifact.Hashes[0].Source | Should -Be 'OfficialDownloadPageLinkedChecksumSidecar'
        Should -Invoke -CommandName Get-OfficialDownloadPageBoundedChecksumResponse -ModuleName Wintainium.provider.official-download-page -Times 1
    }

    It 'rejects a linked checksum whose declared filename does not match the artifact' {
        $digest = '2A9E62747A5E67BA80ACFAEB6924E1CEE0B128BDAC46E6D6D206EC1A2CE96CED'
        Mock -ModuleName Wintainium.provider.official-download-page Invoke-WebRequest {
            param($Method, $Uri)
            $content = if ($Uri -eq 'https://example.com/download/') {
                '<h2>Release 1.0</h2><a href="https://downloads.example.com/app-1.0.exe">Download</a>'
            } else {
                '<html><a href="https://mirror.example.net/app-1.0.exe.sha256">Checksum</a></html>'
            }
            [pscustomobject]@{
                Content = $content
                StatusCode = 200
                Headers = @{ 'Content-Type' = 'text/html' }
                BaseResponse = [pscustomobject]@{ ResponseUri = [Uri]$Uri }
            }
        }
        Mock -ModuleName Wintainium.provider.official-download-page Get-OfficialDownloadPageBoundedChecksumResponse {
            [pscustomobject]@{
                StatusCode = 200
                FinalUri = [Uri]'https://mirror.example.net/app-1.0.exe.sha256'
                ContentType = 'text/plain'
                Content = $digest + '  another-app.exe'
                IsContentTooLarge = $false
                ErrorType = $null
            }
        }
        Mock -ModuleName Wintainium.provider.official-download-page Get-OfficialDownloadPageBoundedHtmlResponse {
            [pscustomobject]@{ StatusCode=200; FinalUri=[Uri]'https://downloads.example.com/app-1.0.exe'; ContentType='application/octet-stream'; Content=$null; IsContentTooLarge=$false; ErrorType=$null }
        }

        $result = Invoke-WintainiumProvider -Request ([pscustomobject]@{
            OperationId = [guid]::NewGuid().ToString()
            Settings = [pscustomobject]@{ pageUri = 'https://example.com/download/' }
        })

        $result.IsSuccessful | Should -BeTrue
        @($result.Releases[0].Artifacts[0].Hashes).Count | Should -Be 0
    }

    It 'rejects a linked checksum redirected to a different filename' {
        $digest = '2A9E62747A5E67BA80ACFAEB6924E1CEE0B128BDAC46E6D6D206EC1A2CE96CED'
        Mock -ModuleName Wintainium.provider.official-download-page Invoke-WebRequest {
            param($Method, $Uri)
            $content = if ($Uri -eq 'https://example.com/download/') {
                '<h2>Release 1.0</h2><a href="https://downloads.example.com/app-1.0.exe">Download</a>'
            } else {
                '<html><a href="https://mirror.example.net/app-1.0.exe.sha256">Checksum</a></html>'
            }
            [pscustomobject]@{
                Content = $content
                StatusCode = 200
                Headers = @{ 'Content-Type' = 'text/html' }
                BaseResponse = [pscustomobject]@{ ResponseUri = [Uri]$Uri }
            }
        }
        Mock -ModuleName Wintainium.provider.official-download-page Get-OfficialDownloadPageBoundedChecksumResponse {
            [pscustomobject]@{
                StatusCode = 200
                FinalUri = [Uri]'https://mirror.example.net/unrelated.sha256'
                ContentType = 'text/plain'
                Content = $digest
                IsContentTooLarge = $false
                ErrorType = $null
            }
        }
        Mock -ModuleName Wintainium.provider.official-download-page Get-OfficialDownloadPageBoundedHtmlResponse {
            [pscustomobject]@{ StatusCode=200; FinalUri=[Uri]'https://downloads.example.com/app-1.0.exe'; ContentType='application/octet-stream'; Content=$null; IsContentTooLarge=$false; ErrorType=$null }
        }

        $result = Invoke-WintainiumProvider -Request ([pscustomobject]@{
            OperationId = [guid]::NewGuid().ToString()
            Settings = [pscustomobject]@{ pageUri = 'https://example.com/download/' }
        })

        $result.IsSuccessful | Should -BeTrue
        @($result.Releases[0].Artifacts[0].Hashes).Count | Should -Be 0
    }

    It 'rejects malformed content returned by a linked checksum resource' {
        Mock -ModuleName Wintainium.provider.official-download-page Invoke-WebRequest {
            param($Method, $Uri)
            $content = if ($Uri -eq 'https://example.com/download/') {
                '<h2>Release 1.0</h2><a href="https://downloads.example.com/app-1.0.exe">Download</a>'
            } else {
                '<html><a href="https://mirror.example.net/app-1.0.exe.sha256">Checksum</a></html>'
            }
            [pscustomobject]@{
                Content = $content
                StatusCode = 200
                Headers = @{ 'Content-Type' = 'text/html' }
                BaseResponse = [pscustomobject]@{ ResponseUri = [Uri]$Uri }
            }
        }
        Mock -ModuleName Wintainium.provider.official-download-page Get-OfficialDownloadPageBoundedChecksumResponse {
            [pscustomobject]@{
                StatusCode = 200
                FinalUri = [Uri]'https://mirror.example.net/app-1.0.exe.sha256'
                ContentType = 'application/octet-stream'
                Content = 'not a valid SHA-256 checksum'
                IsContentTooLarge = $false
                ErrorType = $null
            }
        }
        Mock -ModuleName Wintainium.provider.official-download-page Get-OfficialDownloadPageBoundedHtmlResponse {
            [pscustomobject]@{ StatusCode=200; FinalUri=[Uri]'https://downloads.example.com/app-1.0.exe'; ContentType='application/octet-stream'; Content=$null; IsContentTooLarge=$false; ErrorType=$null }
        }

        $result = Invoke-WintainiumProvider -Request ([pscustomobject]@{
            OperationId = [guid]::NewGuid().ToString()
            Settings = [pscustomobject]@{ pageUri = 'https://example.com/download/' }
        })

        $result.IsSuccessful | Should -BeTrue
        @($result.Releases[0].Artifacts[0].Hashes).Count | Should -Be 0
    }

    It 'accepts multiple publisher checksum mirrors when every returned digest agrees' {
        $digest = '2A9E62747A5E67BA80ACFAEB6924E1CEE0B128BDAC46E6D6D206EC1A2CE96CED'
        Mock -ModuleName Wintainium.provider.official-download-page Invoke-WebRequest {
            param($Method, $Uri)
            $content = if ($Uri -eq 'https://example.com/download/') {
                '<h2>Release 1.0</h2><a href="https://downloads.example.com/app-1.0.exe">Download</a>'
            } else {
                '<html><a href="https://mirror-one.example/app-1.0.exe.sha256">One</a><a href="https://mirror-two.example/app-1.0.exe.sha256">Two</a></html>'
            }
            [pscustomobject]@{
                Content = $content
                StatusCode = 200
                Headers = @{ 'Content-Type' = 'text/html' }
                BaseResponse = [pscustomobject]@{ ResponseUri = [Uri]$Uri }
            }
        }
        Mock -ModuleName Wintainium.provider.official-download-page Get-OfficialDownloadPageBoundedChecksumResponse {
            param($Uri)
            [pscustomobject]@{
                StatusCode = 200
                FinalUri = $Uri
                ContentType = 'application/octet-stream'
                Content = $digest + '  app-1.0.exe'
                IsContentTooLarge = $false
                ErrorType = $null
            }
        }
        Mock -ModuleName Wintainium.provider.official-download-page Get-OfficialDownloadPageBoundedHtmlResponse {
            [pscustomobject]@{ StatusCode=200; FinalUri=[Uri]'https://downloads.example.com/app-1.0.exe'; ContentType='application/octet-stream'; Content=$null; IsContentTooLarge=$false; ErrorType=$null }
        }

        $result = Invoke-WintainiumProvider -Request ([pscustomobject]@{
            OperationId = [guid]::NewGuid().ToString()
            Settings = [pscustomobject]@{ pageUri = 'https://example.com/download/' }
        })

        $result.IsSuccessful | Should -BeTrue
        $result.Releases[0].Artifacts[0].Hashes[0].Value | Should -Be $digest
        $result.Releases[0].Artifacts[0].Hashes[0].Source | Should -Be 'OfficialDownloadPageLinkedChecksumSidecar'
        Should -Invoke -CommandName Get-OfficialDownloadPageBoundedChecksumResponse -ModuleName Wintainium.provider.official-download-page -Times 2
    }

    It 'rejects publisher checksum mirrors when their returned digests disagree' {
        $digestOne = '2A9E62747A5E67BA80ACFAEB6924E1CEE0B128BDAC46E6D6D206EC1A2CE96CED'
        $digestTwo = '3A9E62747A5E67BA80ACFAEB6924E1CEE0B128BDAC46E6D6D206EC1A2CE96CED'
        Mock -ModuleName Wintainium.provider.official-download-page Invoke-WebRequest {
            param($Method, $Uri)
            $content = if ($Uri -eq 'https://example.com/download/') {
                '<h2>Release 1.0</h2><a href="https://downloads.example.com/app-1.0.exe">Download</a>'
            } else {
                '<html><a href="https://mirror-one.example/app-1.0.exe.sha256">One</a><a href="https://mirror-two.example/app-1.0.exe.sha256">Two</a></html>'
            }
            [pscustomobject]@{
                Content = $content
                StatusCode = 200
                Headers = @{ 'Content-Type' = 'text/html' }
                BaseResponse = [pscustomobject]@{ ResponseUri = [Uri]$Uri }
            }
        }
        Mock -ModuleName Wintainium.provider.official-download-page Get-OfficialDownloadPageBoundedChecksumResponse {
            param($Uri)
            $digest = if ($Uri.Host -eq 'mirror-one.example') { $digestOne } else { $digestTwo }
            [pscustomobject]@{
                StatusCode = 200
                FinalUri = $Uri
                ContentType = 'application/octet-stream'
                Content = $digest
                IsContentTooLarge = $false
                ErrorType = $null
            }
        }
        Mock -ModuleName Wintainium.provider.official-download-page Get-OfficialDownloadPageBoundedHtmlResponse {
            [pscustomobject]@{ StatusCode=200; FinalUri=[Uri]'https://downloads.example.com/app-1.0.exe'; ContentType='application/octet-stream'; Content=$null; IsContentTooLarge=$false; ErrorType=$null }
        }

        $result = Invoke-WintainiumProvider -Request ([pscustomobject]@{
            OperationId = [guid]::NewGuid().ToString()
            Settings = [pscustomobject]@{ pageUri = 'https://example.com/download/' }
        })

        $result.IsSuccessful | Should -BeTrue
        @($result.Releases[0].Artifacts[0].Hashes).Count | Should -Be 0
        Should -Invoke -CommandName Get-OfficialDownloadPageBoundedChecksumResponse -ModuleName Wintainium.provider.official-download-page -Times 2
    }

    It 'normalizes SourceForge /download routes before deriving adjacent checksum URLs' {
        InModuleScope Wintainium.provider.official-download-page {
            $digest = 'ABCDEF0123456789ABCDEF0123456789ABCDEF0123456789ABCDEF0123456789'
            Mock Invoke-WebRequest {
                [pscustomobject]@{
                    Content = $digest + '  PeaceSetup.exe'
                    StatusCode = 200
                    Headers = @{ 'Content-Type' = 'text/plain' }
                    BaseResponse = [pscustomobject]@{ ResponseUri = [Uri]'https://sourceforge.net/projects/example/files/PeaceSetup.exe.sha256' }
                }
            }

            $result = Get-OfficialDownloadPageAdjacentSha256Evidence -ArtifactUri ([Uri]'https://sourceforge.net/projects/example/files/PeaceSetup.exe/download') -ArtifactFileName 'PeaceSetup.exe'

            $result.Status | Should -Be 'Resolved'
            $result.Evidence.Value | Should -Be $digest
            $result.SidecarUrl | Should -Be 'https://sourceforge.net/projects/example/files/PeaceSetup.exe.sha256'
            Should -Invoke -CommandName Invoke-WebRequest -Times 1 -ParameterFilter { $Uri -eq 'https://sourceforge.net/projects/example/files/PeaceSetup.exe.sha256' }
        }
    }

    It 'accepts a secure HTML checksum landing redirect only when the exact artifact and one SHA256 claim are present' {
        InModuleScope Wintainium.provider.official-download-page {
            $digest = 'ABCDEF0123456789ABCDEF0123456789ABCDEF0123456789ABCDEF0123456789'
            Mock Invoke-WebRequest {
                [pscustomobject]@{
                    Content = '<html><body>PeaceSetup.exe SHA-256 checksum: ' + $digest + '</body></html>'
                    StatusCode = 200
                    Headers = @{ 'Content-Type' = 'text/html; charset=UTF-8' }
                    BaseResponse = [pscustomobject]@{ ResponseUri = [Uri]'https://downloads.sourceforge.net/project/example/checksum-info' }
                }
            }

            $result = Get-OfficialDownloadPageAdjacentSha256Evidence -ArtifactUri ([Uri]'https://sourceforge.net/projects/example/files/PeaceSetup.exe/download') -ArtifactFileName 'PeaceSetup.exe'

            $result.Status | Should -Be 'Resolved'
            $result.Evidence.Value | Should -Be $digest
            $result.FinalUrl | Should -Be 'https://downloads.sourceforge.net/project/example/checksum-info'
        }
    }

    It 'rejects a secure redirect to a non-checksum binary resource' {
        InModuleScope Wintainium.provider.official-download-page {
            Mock Invoke-WebRequest {
                [pscustomobject]@{
                    Content = 'not a checksum'
                    StatusCode = 200
                    Headers = @{ 'Content-Type' = 'application/octet-stream' }
                    BaseResponse = [pscustomobject]@{ ResponseUri = [Uri]'https://downloads.sourceforge.net/project/example/PeaceSetup.exe' }
                }
            }

            $result = Get-OfficialDownloadPageAdjacentSha256Evidence -ArtifactUri ([Uri]'https://sourceforge.net/projects/example/files/PeaceSetup.exe/download') -ArtifactFileName 'PeaceSetup.exe'

            $result.Status | Should -Be 'RejectedRedirect'
            $result.Evidence | Should -BeNullOrEmpty
        }
    }

}

BeforeAll {
    $script:testRoot = Split-Path -Path (Split-Path -Path $PSScriptRoot -Parent) -Parent
    $script:modulePath = Join-Path -Path $script:testRoot -ChildPath 'core/Wintainium.Core/Wintainium.Core.psd1'
    $script:schemaPath = Join-Path -Path $script:testRoot -ChildPath 'schemas/application-manifest.schema.json'
    $script:fixtureRoot = Join-Path -Path $script:testRoot -ChildPath 'tests/Fixtures/Manifests'

    Import-Module $script:modulePath -Force
}

Describe 'Wintainium manifest validation' {
    It 'accepts a valid portable ZIP manifest against the shared schema' {
        $manifestPath = Join-Path -Path $script:fixtureRoot -ChildPath 'valid-portable-zip.json'
        $result = InModuleScope Wintainium.Core -Parameters @{ Path = $manifestPath; Schema = $script:schemaPath } {
            Test-WintainiumManifestSchema -ManifestPath $Path -SchemaPath $Schema
        }

        $result | Should -Be $true
    }

    It 'rejects a manifest that is missing a required field' {
        $manifestPath = Join-Path -Path $script:fixtureRoot -ChildPath 'invalid-schema.json'
        $result = InModuleScope Wintainium.Core -Parameters @{ Path = $manifestPath; Schema = $script:schemaPath } {
            Test-WintainiumManifestSchema -ManifestPath $Path -SchemaPath $Schema
        }

        $result | Should -Be $false
    }

    It 'accepts an explicit Authenticode signer thumbprint policy' {
        $manifest = Get-Content -LiteralPath (Join-Path $script:fixtureRoot 'valid-exe.json') -Raw | ConvertFrom-Json -AsHashtable
        $manifest.artifact.acquisitionPolicy = @{ mode = 'officialHttpsSourceAllowed' }
        $manifest.artifact.authenticodePolicy = @{ trustedSignerThumbprints = @('E5F90D30C99E27898EC4DB985AAC96130AAB93AE') }
        $manifestPath = Join-Path $TestDrive 'valid-authenticode-policy.wintainium.json'
        $manifest | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath $manifestPath -Encoding utf8
        $result = InModuleScope Wintainium.Core -Parameters @{ Path = $manifestPath; Schema = $script:schemaPath } {
            Test-WintainiumManifestSchema -ManifestPath $Path -SchemaPath $Schema
        }
        $result | Should -BeTrue
    }

    It 'rejects malformed Authenticode signer thumbprints' {
        $manifest = Get-Content -LiteralPath (Join-Path $script:fixtureRoot 'valid-exe.json') -Raw | ConvertFrom-Json -AsHashtable
        $manifest.artifact.acquisitionPolicy = @{ mode = 'officialHttpsSourceAllowed' }
        $manifest.artifact.authenticodePolicy = @{ trustedSignerThumbprints = @('not-a-certificate-thumbprint') }
        $manifestPath = Join-Path $TestDrive 'invalid-authenticode-policy.wintainium.json'
        $manifest | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath $manifestPath -Encoding utf8
        $result = InModuleScope Wintainium.Core -Parameters @{ Path = $manifestPath; Schema = $script:schemaPath } {
            Test-WintainiumManifestSchema -ManifestPath $Path -SchemaPath $Schema
        }
        $result | Should -BeFalse
    }

    It 'reports prohibited manifest information during semantic validation' {
        $manifestPath = Join-Path -Path $script:fixtureRoot -ChildPath 'manifest-with-prohibited-key.json'
        $result = InModuleScope Wintainium.Core -Parameters @{ Path = $manifestPath } {
            $loadResult = Import-WintainiumManifest -Path $Path
            @($loadResult.Errors)
        }

        $result.Count | Should -BeGreaterThan 0
        $result[0].Code | Should -Be 'ManifestContainsProhibitedInformation'
    }
}

function Get-WintainiumPortableExecutableArchitectureFromStream {
    [CmdletBinding()]
    param([Parameter(Mandatory)][System.IO.Stream]$Stream)

    $originalPosition = if ($Stream.CanSeek) { $Stream.Position } else { 0 }
    $reader = $null
    try {
        if (-not $Stream.CanSeek -or $Stream.Length -lt 64) { return 'unknown' }
        $reader = [System.IO.BinaryReader]::new($Stream, [System.Text.Encoding]::ASCII, $true)
        $Stream.Position = 0
        if ($reader.ReadUInt16() -ne 0x5A4D) { return 'unknown' }
        $Stream.Position = 0x3C
        $peOffset = [int64]$reader.ReadInt32()
        if ($peOffset -lt 0 -or $peOffset -gt ($Stream.Length - 6) -or $peOffset -gt 1048576) { return 'unknown' }
        $Stream.Position = $peOffset
        if ($reader.ReadUInt32() -ne 0x00004550) { return 'unknown' }
        switch ([int]$reader.ReadUInt16()) {
            0x014C { return 'x86' }
            0x8664 { return 'x64' }
            0xAA64 { return 'arm64' }
            default { return 'unknown' }
        }
    }
    catch { return 'unknown' }
    finally {
        if ($null -ne $reader) { $reader.Dispose() }
        if ($Stream.CanSeek) { try { $Stream.Position = $originalPosition } catch {} }
    }
}

function Get-WintainiumStaticAuthenticodeEvidence {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path)

    if (-not (Get-Command Get-AuthenticodeSignature -ErrorAction SilentlyContinue)) {
        return [pscustomobject][ordered]@{ Available=$false; Status='Unavailable'; SignerSubject=$null; SignerThumbprint=$null; SignatureType=$null; Message='Authenticode inspection is unavailable on this platform.' }
    }
    try {
        $signature = Get-AuthenticodeSignature -LiteralPath $Path -ErrorAction Stop
        $signer = $signature.SignerCertificate
        [pscustomobject][ordered]@{
            Available=$true
            Status=[string]$signature.Status
            SignerSubject=if ($null -ne $signer) { [string]$signer.Subject } else { $null }
            SignerThumbprint=if ($null -ne $signer) { [string]$signer.Thumbprint } else { $null }
            SignatureType=if ($signature.PSObject.Properties['SignatureType']) { [string]$signature.SignatureType } else { $null }
            Message=[string]$signature.StatusMessage
        }
    }
    catch {
        [pscustomobject][ordered]@{ Available=$true; Status='InspectionError'; SignerSubject=$null; SignerThumbprint=$null; SignatureType=$null; Message='Authenticode inspection failed.' }
    }
}

function Resolve-WintainiumMsiTemplateArchitecture {
    [CmdletBinding()]
    param([AllowNull()][string]$Template)

    $platform = if ([string]::IsNullOrWhiteSpace($Template)) { '' } else { ($Template -split ';',2)[0].Trim() }
    switch -Regex ($platform) {
        '^(Intel|x86)
        return [pscustomobject][ordered]@{ Status='Unavailable'; Architecture='unknown'; Template=$null; Inspector='msi-summary'; Reason='Windows Installer static metadata inspection is available only on Windows.' }
    }
    $installer = $null
    $database = $null
    $summary = $null
    try {
        $installer = New-Object -ComObject WindowsInstaller.Installer
        # Open the MSI database read-only. No installation or custom action is invoked.
        $database = $installer.OpenDatabase($Path, 0)
        $summary = $database.SummaryInformation(0)
        $template = [string]$summary.Property(7)
        $architecture = Resolve-WintainiumMsiTemplateArchitecture -Template $template
        $status = if ($architecture -in @('x86','x64','arm64')) { 'Resolved' } else { 'Unresolved' }
        [pscustomobject][ordered]@{
            Status=$status; Architecture=$architecture; Template=$template; Inspector='msi-summary'
            Reason=if ($status -eq 'Resolved') { 'Architecture was read from the MSI Summary Information Template field.' } else { 'MSI Summary Information does not identify a supported architecture.' }
        }
    }
    catch {
        [pscustomobject][ordered]@{ Status='Unresolved'; Architecture='unknown'; Template=$null; Inspector='msi-summary'; Reason='MSI static metadata could not be read.' }
    }
    finally {
        foreach ($comObject in @($summary,$database,$installer)) {
            if ($null -ne $comObject -and [System.Runtime.InteropServices.Marshal]::IsComObject($comObject)) {
                try { [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($comObject) } catch {}
            }
        }
    }
}

function Inspect-WintainiumArtifactStaticArchitecture {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path,[string]$Format)

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        return [pscustomobject][ordered]@{ IsSuccessful=$false; Status='Unresolved'; ReasonCode='ArtifactMissing'; Path=$Path; SHA256=$null; Authenticode=$null; Format=$Format; OuterArchitecture='unknown'; PayloadArchitectures=@(); ResolvedArchitecture=$null; Inspector='native-static'; Reason='Artifact file is missing.' }
    }
    $resolvedFormat = ([string]$Format).Trim().ToLowerInvariant()
    if ([string]::IsNullOrWhiteSpace($resolvedFormat)) { $resolvedFormat=[System.IO.Path]::GetExtension($Path).TrimStart('.').ToLowerInvariant() }
    $hash = $null
    try { $hash=(Get-FileHash -LiteralPath $Path -Algorithm SHA256 -ErrorAction Stop).Hash.ToUpperInvariant() } catch {}
    $signature = Get-WintainiumStaticAuthenticodeEvidence -Path $Path
    $outer = 'unknown'
    $payloadArchitectures = @()
    $resolvedArchitecture = $null
    $inspector = 'native-static'
    $status = 'Unresolved'
    $reasonCode = 'ArchitectureEvidenceInsufficient'
    $reason = 'Static inspection did not find enough evidence to resolve payload architecture.'

    if ($resolvedFormat -eq 'exe' -or [System.IO.Path]::GetExtension($Path) -ieq '.exe') {
        $outer = Get-WintainiumPortableExecutableArchitecture -Path $Path
        $inspector='native-pe-header'
        $reason='The PE header establishes the outer executable architecture only; it does not establish the installed payload architecture.'
    }
    elseif ($resolvedFormat -eq 'msi' -or [System.IO.Path]::GetExtension($Path) -ieq '.msi') {
        $msiEvidence=Get-WintainiumMsiStaticArchitecture -Path $Path
        $inspector=$msiEvidence.Inspector
        $payloadArchitectures=@($msiEvidence.Architecture)
        if ($msiEvidence.Status -eq 'Resolved' -and $msiEvidence.Architecture -in @('x86','x64','arm64')) {
            $resolvedArchitecture=[string]$msiEvidence.Architecture
            $status='Resolved'
            $reasonCode='MsiPackageArchitectureResolved'
            $reason=[string]$msiEvidence.Reason
        } else { $reason=[string]$msiEvidence.Reason }
    }
    elseif ($resolvedFormat -eq 'zip' -or [System.IO.Path]::GetExtension($Path) -ieq '.zip') {
        $inspector='native-zip-pe-scan'
        try {
            Add-Type -AssemblyName System.IO.Compression -ErrorAction Stop
            $archive=[System.IO.Compression.ZipFile]::OpenRead($Path)
            $machines=[System.Collections.Generic.List[string]]::new()
            $unknownBinaryCount=0
            $entryCount=0
            $inspectionBudget=33554432
            $scanComplete=$true
            try {
                foreach ($entry in $archive.Entries) {
                    $entryCount++
                    if ($entryCount -gt 2048) { throw 'ZIP entry count exceeds static-inspection limit.' }
                    $extension=[System.IO.Path]::GetExtension($entry.FullName).ToLowerInvariant()
                    if ($extension -notin @('.exe','.dll','.sys','.ocx')) { continue }
                    if ($inspectionBudget -le 0) { $scanComplete=$false; break }
                    $entryStream=$null
                    $memory=$null
                    try {
                        $entryStream=$entry.Open()
                        $memory=[System.IO.MemoryStream]::new()
                        $buffer=[byte[]]::new(4096)
                        while ($memory.Length -lt 1048576 -and $inspectionBudget -gt 0) {
                            $read=$entryStream.Read($buffer,0,[int][Math]::Min($buffer.Length,$inspectionBudget))
                            if ($read -le 0) { break }
                            $memory.Write($buffer,0,$read)
                            $inspectionBudget-=$read
                        }
                        if ($inspectionBudget -le 0) { $scanComplete=$false }
                        $memory.Position=0
                        $architecture=Get-WintainiumPortableExecutableArchitectureFromStream -Stream $memory
                        if ($architecture -ne 'unknown') { $machines.Add($architecture) }
                        else { $unknownBinaryCount++ }
                    } finally {
                        if ($null -ne $memory) { $memory.Dispose() }
                        if ($null -ne $entryStream) { $entryStream.Dispose() }
                    }
                }
            } finally { $archive.Dispose() }
            $unique=@($machines | Sort-Object -Unique)
            $payloadArchitectures=$unique
            if (-not $scanComplete) {
                $reasonCode='InspectionLimitExceeded'
                $reason='The ZIP scan reached its bounded inspection budget; architecture cannot be resolved from an incomplete scan.'
            } elseif ($unknownBinaryCount -gt 0) {
                $reasonCode='UnrecognizedPayloadBinary'
                $reason='At least one executable payload entry did not contain a recognized PE architecture; package architecture remains unresolved.'
            } elseif ($unique.Count -eq 1) {
                $resolvedArchitecture=[string]$unique[0]
                $status='Resolved'
                $reasonCode='ZipPayloadArchitectureResolved'
                $reason='All inspected PE payload files report the same architecture.'
            } elseif ($unique.Count -gt 1) {
                $reasonCode='MixedPayloadArchitectures'
                $reason='The ZIP contains PE payloads with conflicting architectures; package architecture remains unresolved.'
            } else {
                $reason='The ZIP contains no identifiable PE payload architecture within static-inspection limits.'
            }
        } catch {
            $reasonCode='StaticInspectionFailed'
            $reason='ZIP static inspection failed or the archive was malformed.'
        }
    }
    [pscustomobject][ordered]@{
        IsSuccessful=($status -eq 'Resolved')
        Status=$status
        ReasonCode=$reasonCode
        Path=$Path
        SHA256=$hash
        Authenticode=$signature
        Format=$resolvedFormat
        OuterArchitecture=$outer
        PayloadArchitectures=@($payloadArchitectures)
        ResolvedArchitecture=$resolvedArchitecture
        Inspector=$inspector
        Reason=$reason
    }
}
 { return 'x86' }
        '^(x64|AMD64)
        return [pscustomobject][ordered]@{ Status='Unavailable'; Architecture='unknown'; Template=$null; Inspector='msi-summary'; Reason='Windows Installer static metadata inspection is available only on Windows.' }
    }
    $installer = $null
    $database = $null
    $summary = $null
    try {
        $installer = New-Object -ComObject WindowsInstaller.Installer
        # Open the MSI database read-only. No installation or custom action is invoked.
        $database = $installer.OpenDatabase($Path, 0)
        $summary = $database.SummaryInformation(0)
        $template = [string]$summary.Property(7)
        $platform = ($template -split ';',2)[0].Trim()
        $architecture = switch -Regex ($platform) {
            '^(Intel|x86)$' { 'x86'; break }
            '^(x64|AMD64)$' { 'x64'; break }
            '^(Arm64)$' { 'arm64'; break }
            '^(Intel64|IA64)$' { 'ia64'; break }
            default { 'unknown' }
        }
        $status = if ($architecture -in @('x86','x64','arm64')) { 'Resolved' } else { 'Unresolved' }
        [pscustomobject][ordered]@{
            Status=$status; Architecture=$architecture; Template=$template; Inspector='msi-summary'
            Reason=if ($status -eq 'Resolved') { 'Architecture was read from the MSI Summary Information Template field.' } else { 'MSI Summary Information does not identify a supported architecture.' }
        }
    }
    catch {
        [pscustomobject][ordered]@{ Status='Unresolved'; Architecture='unknown'; Template=$null; Inspector='msi-summary'; Reason='MSI static metadata could not be read.' }
    }
    finally {
        foreach ($comObject in @($summary,$database,$installer)) {
            if ($null -ne $comObject -and [System.Runtime.InteropServices.Marshal]::IsComObject($comObject)) {
                try { [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($comObject) } catch {}
            }
        }
    }
}

function Inspect-WintainiumArtifactStaticArchitecture {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path,[string]$Format)

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        return [pscustomobject][ordered]@{ IsSuccessful=$false; Status='Unresolved'; ReasonCode='ArtifactMissing'; Path=$Path; SHA256=$null; Authenticode=$null; Format=$Format; OuterArchitecture='unknown'; PayloadArchitectures=@(); ResolvedArchitecture=$null; Inspector='native-static'; Reason='Artifact file is missing.' }
    }
    $resolvedFormat = ([string]$Format).Trim().ToLowerInvariant()
    if ([string]::IsNullOrWhiteSpace($resolvedFormat)) { $resolvedFormat=[System.IO.Path]::GetExtension($Path).TrimStart('.').ToLowerInvariant() }
    $hash = $null
    try { $hash=(Get-FileHash -LiteralPath $Path -Algorithm SHA256 -ErrorAction Stop).Hash.ToUpperInvariant() } catch {}
    $signature = Get-WintainiumStaticAuthenticodeEvidence -Path $Path
    $outer = 'unknown'
    $payloadArchitectures = @()
    $resolvedArchitecture = $null
    $inspector = 'native-static'
    $status = 'Unresolved'
    $reasonCode = 'ArchitectureEvidenceInsufficient'
    $reason = 'Static inspection did not find enough evidence to resolve payload architecture.'

    if ($resolvedFormat -eq 'exe' -or [System.IO.Path]::GetExtension($Path) -ieq '.exe') {
        $outer = Get-WintainiumPortableExecutableArchitecture -Path $Path
        $inspector='native-pe-header'
        $reason='The PE header establishes the outer executable architecture only; it does not establish the installed payload architecture.'
    }
    elseif ($resolvedFormat -eq 'msi' -or [System.IO.Path]::GetExtension($Path) -ieq '.msi') {
        $msiEvidence=Get-WintainiumMsiStaticArchitecture -Path $Path
        $inspector=$msiEvidence.Inspector
        $payloadArchitectures=@($msiEvidence.Architecture)
        if ($msiEvidence.Status -eq 'Resolved' -and $msiEvidence.Architecture -in @('x86','x64','arm64')) {
            $resolvedArchitecture=[string]$msiEvidence.Architecture
            $status='Resolved'
            $reasonCode='MsiPackageArchitectureResolved'
            $reason=[string]$msiEvidence.Reason
        } else { $reason=[string]$msiEvidence.Reason }
    }
    elseif ($resolvedFormat -eq 'zip' -or [System.IO.Path]::GetExtension($Path) -ieq '.zip') {
        $inspector='native-zip-pe-scan'
        try {
            Add-Type -AssemblyName System.IO.Compression -ErrorAction Stop
            $archive=[System.IO.Compression.ZipFile]::OpenRead($Path)
            $machines=[System.Collections.Generic.List[string]]::new()
            $unknownBinaryCount=0
            $entryCount=0
            $inspectionBudget=33554432
            $scanComplete=$true
            try {
                foreach ($entry in $archive.Entries) {
                    $entryCount++
                    if ($entryCount -gt 2048) { throw 'ZIP entry count exceeds static-inspection limit.' }
                    $extension=[System.IO.Path]::GetExtension($entry.FullName).ToLowerInvariant()
                    if ($extension -notin @('.exe','.dll','.sys','.ocx')) { continue }
                    if ($inspectionBudget -le 0) { $scanComplete=$false; break }
                    $entryStream=$null
                    $memory=$null
                    try {
                        $entryStream=$entry.Open()
                        $memory=[System.IO.MemoryStream]::new()
                        $buffer=[byte[]]::new(4096)
                        while ($memory.Length -lt 1048576 -and $inspectionBudget -gt 0) {
                            $read=$entryStream.Read($buffer,0,[int][Math]::Min($buffer.Length,$inspectionBudget))
                            if ($read -le 0) { break }
                            $memory.Write($buffer,0,$read)
                            $inspectionBudget-=$read
                        }
                        if ($inspectionBudget -le 0) { $scanComplete=$false }
                        $memory.Position=0
                        $architecture=Get-WintainiumPortableExecutableArchitectureFromStream -Stream $memory
                        if ($architecture -ne 'unknown') { $machines.Add($architecture) }
                        else { $unknownBinaryCount++ }
                    } finally {
                        if ($null -ne $memory) { $memory.Dispose() }
                        if ($null -ne $entryStream) { $entryStream.Dispose() }
                    }
                }
            } finally { $archive.Dispose() }
            $unique=@($machines | Sort-Object -Unique)
            $payloadArchitectures=$unique
            if (-not $scanComplete) {
                $reasonCode='InspectionLimitExceeded'
                $reason='The ZIP scan reached its bounded inspection budget; architecture cannot be resolved from an incomplete scan.'
            } elseif ($unknownBinaryCount -gt 0) {
                $reasonCode='UnrecognizedPayloadBinary'
                $reason='At least one executable payload entry did not contain a recognized PE architecture; package architecture remains unresolved.'
            } elseif ($unique.Count -eq 1) {
                $resolvedArchitecture=[string]$unique[0]
                $status='Resolved'
                $reasonCode='ZipPayloadArchitectureResolved'
                $reason='All inspected PE payload files report the same architecture.'
            } elseif ($unique.Count -gt 1) {
                $reasonCode='MixedPayloadArchitectures'
                $reason='The ZIP contains PE payloads with conflicting architectures; package architecture remains unresolved.'
            } else {
                $reason='The ZIP contains no identifiable PE payload architecture within static-inspection limits.'
            }
        } catch {
            $reasonCode='StaticInspectionFailed'
            $reason='ZIP static inspection failed or the archive was malformed.'
        }
    }
    [pscustomobject][ordered]@{
        IsSuccessful=($status -eq 'Resolved')
        Status=$status
        ReasonCode=$reasonCode
        Path=$Path
        SHA256=$hash
        Authenticode=$signature
        Format=$resolvedFormat
        OuterArchitecture=$outer
        PayloadArchitectures=@($payloadArchitectures)
        ResolvedArchitecture=$resolvedArchitecture
        Inspector=$inspector
        Reason=$reason
    }
}
 { return 'x64' }
        '^(Arm64)
        return [pscustomobject][ordered]@{ Status='Unavailable'; Architecture='unknown'; Template=$null; Inspector='msi-summary'; Reason='Windows Installer static metadata inspection is available only on Windows.' }
    }
    $installer = $null
    $database = $null
    $summary = $null
    try {
        $installer = New-Object -ComObject WindowsInstaller.Installer
        # Open the MSI database read-only. No installation or custom action is invoked.
        $database = $installer.OpenDatabase($Path, 0)
        $summary = $database.SummaryInformation(0)
        $template = [string]$summary.Property(7)
        $platform = ($template -split ';',2)[0].Trim()
        $architecture = switch -Regex ($platform) {
            '^(Intel|x86)$' { 'x86'; break }
            '^(x64|AMD64)$' { 'x64'; break }
            '^(Arm64)$' { 'arm64'; break }
            '^(Intel64|IA64)$' { 'ia64'; break }
            default { 'unknown' }
        }
        $status = if ($architecture -in @('x86','x64','arm64')) { 'Resolved' } else { 'Unresolved' }
        [pscustomobject][ordered]@{
            Status=$status; Architecture=$architecture; Template=$template; Inspector='msi-summary'
            Reason=if ($status -eq 'Resolved') { 'Architecture was read from the MSI Summary Information Template field.' } else { 'MSI Summary Information does not identify a supported architecture.' }
        }
    }
    catch {
        [pscustomobject][ordered]@{ Status='Unresolved'; Architecture='unknown'; Template=$null; Inspector='msi-summary'; Reason='MSI static metadata could not be read.' }
    }
    finally {
        foreach ($comObject in @($summary,$database,$installer)) {
            if ($null -ne $comObject -and [System.Runtime.InteropServices.Marshal]::IsComObject($comObject)) {
                try { [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($comObject) } catch {}
            }
        }
    }
}

function Inspect-WintainiumArtifactStaticArchitecture {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path,[string]$Format)

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        return [pscustomobject][ordered]@{ IsSuccessful=$false; Status='Unresolved'; ReasonCode='ArtifactMissing'; Path=$Path; SHA256=$null; Authenticode=$null; Format=$Format; OuterArchitecture='unknown'; PayloadArchitectures=@(); ResolvedArchitecture=$null; Inspector='native-static'; Reason='Artifact file is missing.' }
    }
    $resolvedFormat = ([string]$Format).Trim().ToLowerInvariant()
    if ([string]::IsNullOrWhiteSpace($resolvedFormat)) { $resolvedFormat=[System.IO.Path]::GetExtension($Path).TrimStart('.').ToLowerInvariant() }
    $hash = $null
    try { $hash=(Get-FileHash -LiteralPath $Path -Algorithm SHA256 -ErrorAction Stop).Hash.ToUpperInvariant() } catch {}
    $signature = Get-WintainiumStaticAuthenticodeEvidence -Path $Path
    $outer = 'unknown'
    $payloadArchitectures = @()
    $resolvedArchitecture = $null
    $inspector = 'native-static'
    $status = 'Unresolved'
    $reasonCode = 'ArchitectureEvidenceInsufficient'
    $reason = 'Static inspection did not find enough evidence to resolve payload architecture.'

    if ($resolvedFormat -eq 'exe' -or [System.IO.Path]::GetExtension($Path) -ieq '.exe') {
        $outer = Get-WintainiumPortableExecutableArchitecture -Path $Path
        $inspector='native-pe-header'
        $reason='The PE header establishes the outer executable architecture only; it does not establish the installed payload architecture.'
    }
    elseif ($resolvedFormat -eq 'msi' -or [System.IO.Path]::GetExtension($Path) -ieq '.msi') {
        $msiEvidence=Get-WintainiumMsiStaticArchitecture -Path $Path
        $inspector=$msiEvidence.Inspector
        $payloadArchitectures=@($msiEvidence.Architecture)
        if ($msiEvidence.Status -eq 'Resolved' -and $msiEvidence.Architecture -in @('x86','x64','arm64')) {
            $resolvedArchitecture=[string]$msiEvidence.Architecture
            $status='Resolved'
            $reasonCode='MsiPackageArchitectureResolved'
            $reason=[string]$msiEvidence.Reason
        } else { $reason=[string]$msiEvidence.Reason }
    }
    elseif ($resolvedFormat -eq 'zip' -or [System.IO.Path]::GetExtension($Path) -ieq '.zip') {
        $inspector='native-zip-pe-scan'
        try {
            Add-Type -AssemblyName System.IO.Compression -ErrorAction Stop
            $archive=[System.IO.Compression.ZipFile]::OpenRead($Path)
            $machines=[System.Collections.Generic.List[string]]::new()
            $unknownBinaryCount=0
            $entryCount=0
            $inspectionBudget=33554432
            $scanComplete=$true
            try {
                foreach ($entry in $archive.Entries) {
                    $entryCount++
                    if ($entryCount -gt 2048) { throw 'ZIP entry count exceeds static-inspection limit.' }
                    $extension=[System.IO.Path]::GetExtension($entry.FullName).ToLowerInvariant()
                    if ($extension -notin @('.exe','.dll','.sys','.ocx')) { continue }
                    if ($inspectionBudget -le 0) { $scanComplete=$false; break }
                    $entryStream=$null
                    $memory=$null
                    try {
                        $entryStream=$entry.Open()
                        $memory=[System.IO.MemoryStream]::new()
                        $buffer=[byte[]]::new(4096)
                        while ($memory.Length -lt 1048576 -and $inspectionBudget -gt 0) {
                            $read=$entryStream.Read($buffer,0,[int][Math]::Min($buffer.Length,$inspectionBudget))
                            if ($read -le 0) { break }
                            $memory.Write($buffer,0,$read)
                            $inspectionBudget-=$read
                        }
                        if ($inspectionBudget -le 0) { $scanComplete=$false }
                        $memory.Position=0
                        $architecture=Get-WintainiumPortableExecutableArchitectureFromStream -Stream $memory
                        if ($architecture -ne 'unknown') { $machines.Add($architecture) }
                        else { $unknownBinaryCount++ }
                    } finally {
                        if ($null -ne $memory) { $memory.Dispose() }
                        if ($null -ne $entryStream) { $entryStream.Dispose() }
                    }
                }
            } finally { $archive.Dispose() }
            $unique=@($machines | Sort-Object -Unique)
            $payloadArchitectures=$unique
            if (-not $scanComplete) {
                $reasonCode='InspectionLimitExceeded'
                $reason='The ZIP scan reached its bounded inspection budget; architecture cannot be resolved from an incomplete scan.'
            } elseif ($unknownBinaryCount -gt 0) {
                $reasonCode='UnrecognizedPayloadBinary'
                $reason='At least one executable payload entry did not contain a recognized PE architecture; package architecture remains unresolved.'
            } elseif ($unique.Count -eq 1) {
                $resolvedArchitecture=[string]$unique[0]
                $status='Resolved'
                $reasonCode='ZipPayloadArchitectureResolved'
                $reason='All inspected PE payload files report the same architecture.'
            } elseif ($unique.Count -gt 1) {
                $reasonCode='MixedPayloadArchitectures'
                $reason='The ZIP contains PE payloads with conflicting architectures; package architecture remains unresolved.'
            } else {
                $reason='The ZIP contains no identifiable PE payload architecture within static-inspection limits.'
            }
        } catch {
            $reasonCode='StaticInspectionFailed'
            $reason='ZIP static inspection failed or the archive was malformed.'
        }
    }
    [pscustomobject][ordered]@{
        IsSuccessful=($status -eq 'Resolved')
        Status=$status
        ReasonCode=$reasonCode
        Path=$Path
        SHA256=$hash
        Authenticode=$signature
        Format=$resolvedFormat
        OuterArchitecture=$outer
        PayloadArchitectures=@($payloadArchitectures)
        ResolvedArchitecture=$resolvedArchitecture
        Inspector=$inspector
        Reason=$reason
    }
}
 { return 'arm64' }
        '^(Intel64|IA64)
        return [pscustomobject][ordered]@{ Status='Unavailable'; Architecture='unknown'; Template=$null; Inspector='msi-summary'; Reason='Windows Installer static metadata inspection is available only on Windows.' }
    }
    $installer = $null
    $database = $null
    $summary = $null
    try {
        $installer = New-Object -ComObject WindowsInstaller.Installer
        # Open the MSI database read-only. No installation or custom action is invoked.
        $database = $installer.OpenDatabase($Path, 0)
        $summary = $database.SummaryInformation(0)
        $template = [string]$summary.Property(7)
        $platform = ($template -split ';',2)[0].Trim()
        $architecture = switch -Regex ($platform) {
            '^(Intel|x86)$' { 'x86'; break }
            '^(x64|AMD64)$' { 'x64'; break }
            '^(Arm64)$' { 'arm64'; break }
            '^(Intel64|IA64)$' { 'ia64'; break }
            default { 'unknown' }
        }
        $status = if ($architecture -in @('x86','x64','arm64')) { 'Resolved' } else { 'Unresolved' }
        [pscustomobject][ordered]@{
            Status=$status; Architecture=$architecture; Template=$template; Inspector='msi-summary'
            Reason=if ($status -eq 'Resolved') { 'Architecture was read from the MSI Summary Information Template field.' } else { 'MSI Summary Information does not identify a supported architecture.' }
        }
    }
    catch {
        [pscustomobject][ordered]@{ Status='Unresolved'; Architecture='unknown'; Template=$null; Inspector='msi-summary'; Reason='MSI static metadata could not be read.' }
    }
    finally {
        foreach ($comObject in @($summary,$database,$installer)) {
            if ($null -ne $comObject -and [System.Runtime.InteropServices.Marshal]::IsComObject($comObject)) {
                try { [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($comObject) } catch {}
            }
        }
    }
}

function Inspect-WintainiumArtifactStaticArchitecture {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path,[string]$Format)

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        return [pscustomobject][ordered]@{ IsSuccessful=$false; Status='Unresolved'; ReasonCode='ArtifactMissing'; Path=$Path; SHA256=$null; Authenticode=$null; Format=$Format; OuterArchitecture='unknown'; PayloadArchitectures=@(); ResolvedArchitecture=$null; Inspector='native-static'; Reason='Artifact file is missing.' }
    }
    $resolvedFormat = ([string]$Format).Trim().ToLowerInvariant()
    if ([string]::IsNullOrWhiteSpace($resolvedFormat)) { $resolvedFormat=[System.IO.Path]::GetExtension($Path).TrimStart('.').ToLowerInvariant() }
    $hash = $null
    try { $hash=(Get-FileHash -LiteralPath $Path -Algorithm SHA256 -ErrorAction Stop).Hash.ToUpperInvariant() } catch {}
    $signature = Get-WintainiumStaticAuthenticodeEvidence -Path $Path
    $outer = 'unknown'
    $payloadArchitectures = @()
    $resolvedArchitecture = $null
    $inspector = 'native-static'
    $status = 'Unresolved'
    $reasonCode = 'ArchitectureEvidenceInsufficient'
    $reason = 'Static inspection did not find enough evidence to resolve payload architecture.'

    if ($resolvedFormat -eq 'exe' -or [System.IO.Path]::GetExtension($Path) -ieq '.exe') {
        $outer = Get-WintainiumPortableExecutableArchitecture -Path $Path
        $inspector='native-pe-header'
        $reason='The PE header establishes the outer executable architecture only; it does not establish the installed payload architecture.'
    }
    elseif ($resolvedFormat -eq 'msi' -or [System.IO.Path]::GetExtension($Path) -ieq '.msi') {
        $msiEvidence=Get-WintainiumMsiStaticArchitecture -Path $Path
        $inspector=$msiEvidence.Inspector
        $payloadArchitectures=@($msiEvidence.Architecture)
        if ($msiEvidence.Status -eq 'Resolved' -and $msiEvidence.Architecture -in @('x86','x64','arm64')) {
            $resolvedArchitecture=[string]$msiEvidence.Architecture
            $status='Resolved'
            $reasonCode='MsiPackageArchitectureResolved'
            $reason=[string]$msiEvidence.Reason
        } else { $reason=[string]$msiEvidence.Reason }
    }
    elseif ($resolvedFormat -eq 'zip' -or [System.IO.Path]::GetExtension($Path) -ieq '.zip') {
        $inspector='native-zip-pe-scan'
        try {
            Add-Type -AssemblyName System.IO.Compression -ErrorAction Stop
            $archive=[System.IO.Compression.ZipFile]::OpenRead($Path)
            $machines=[System.Collections.Generic.List[string]]::new()
            $unknownBinaryCount=0
            $entryCount=0
            $inspectionBudget=33554432
            $scanComplete=$true
            try {
                foreach ($entry in $archive.Entries) {
                    $entryCount++
                    if ($entryCount -gt 2048) { throw 'ZIP entry count exceeds static-inspection limit.' }
                    $extension=[System.IO.Path]::GetExtension($entry.FullName).ToLowerInvariant()
                    if ($extension -notin @('.exe','.dll','.sys','.ocx')) { continue }
                    if ($inspectionBudget -le 0) { $scanComplete=$false; break }
                    $entryStream=$null
                    $memory=$null
                    try {
                        $entryStream=$entry.Open()
                        $memory=[System.IO.MemoryStream]::new()
                        $buffer=[byte[]]::new(4096)
                        while ($memory.Length -lt 1048576 -and $inspectionBudget -gt 0) {
                            $read=$entryStream.Read($buffer,0,[int][Math]::Min($buffer.Length,$inspectionBudget))
                            if ($read -le 0) { break }
                            $memory.Write($buffer,0,$read)
                            $inspectionBudget-=$read
                        }
                        if ($inspectionBudget -le 0) { $scanComplete=$false }
                        $memory.Position=0
                        $architecture=Get-WintainiumPortableExecutableArchitectureFromStream -Stream $memory
                        if ($architecture -ne 'unknown') { $machines.Add($architecture) }
                        else { $unknownBinaryCount++ }
                    } finally {
                        if ($null -ne $memory) { $memory.Dispose() }
                        if ($null -ne $entryStream) { $entryStream.Dispose() }
                    }
                }
            } finally { $archive.Dispose() }
            $unique=@($machines | Sort-Object -Unique)
            $payloadArchitectures=$unique
            if (-not $scanComplete) {
                $reasonCode='InspectionLimitExceeded'
                $reason='The ZIP scan reached its bounded inspection budget; architecture cannot be resolved from an incomplete scan.'
            } elseif ($unknownBinaryCount -gt 0) {
                $reasonCode='UnrecognizedPayloadBinary'
                $reason='At least one executable payload entry did not contain a recognized PE architecture; package architecture remains unresolved.'
            } elseif ($unique.Count -eq 1) {
                $resolvedArchitecture=[string]$unique[0]
                $status='Resolved'
                $reasonCode='ZipPayloadArchitectureResolved'
                $reason='All inspected PE payload files report the same architecture.'
            } elseif ($unique.Count -gt 1) {
                $reasonCode='MixedPayloadArchitectures'
                $reason='The ZIP contains PE payloads with conflicting architectures; package architecture remains unresolved.'
            } else {
                $reason='The ZIP contains no identifiable PE payload architecture within static-inspection limits.'
            }
        } catch {
            $reasonCode='StaticInspectionFailed'
            $reason='ZIP static inspection failed or the archive was malformed.'
        }
    }
    [pscustomobject][ordered]@{
        IsSuccessful=($status -eq 'Resolved')
        Status=$status
        ReasonCode=$reasonCode
        Path=$Path
        SHA256=$hash
        Authenticode=$signature
        Format=$resolvedFormat
        OuterArchitecture=$outer
        PayloadArchitectures=@($payloadArchitectures)
        ResolvedArchitecture=$resolvedArchitecture
        Inspector=$inspector
        Reason=$reason
    }
}
 { return 'ia64' }
        default { return 'unknown' }
    }
}

function Get-WintainiumMsiStaticArchitecture {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path)

    if (-not $IsWindows -and $env:OS -ne 'Windows_NT') {
        return [pscustomobject][ordered]@{ Status='Unavailable'; Architecture='unknown'; Template=$null; Inspector='msi-summary'; Reason='Windows Installer static metadata inspection is available only on Windows.' }
    }
    $installer = $null
    $database = $null
    $summary = $null
    try {
        $installer = New-Object -ComObject WindowsInstaller.Installer
        # Open the MSI database read-only. No installation or custom action is invoked.
        $database = $installer.OpenDatabase($Path, 0)
        $summary = $database.SummaryInformation(0)
        $template = [string]$summary.Property(7)
        $platform = ($template -split ';',2)[0].Trim()
        $architecture = switch -Regex ($platform) {
            '^(Intel|x86)$' { 'x86'; break }
            '^(x64|AMD64)$' { 'x64'; break }
            '^(Arm64)$' { 'arm64'; break }
            '^(Intel64|IA64)$' { 'ia64'; break }
            default { 'unknown' }
        }
        $status = if ($architecture -in @('x86','x64','arm64')) { 'Resolved' } else { 'Unresolved' }
        [pscustomobject][ordered]@{
            Status=$status; Architecture=$architecture; Template=$template; Inspector='msi-summary'
            Reason=if ($status -eq 'Resolved') { 'Architecture was read from the MSI Summary Information Template field.' } else { 'MSI Summary Information does not identify a supported architecture.' }
        }
    }
    catch {
        [pscustomobject][ordered]@{ Status='Unresolved'; Architecture='unknown'; Template=$null; Inspector='msi-summary'; Reason='MSI static metadata could not be read.' }
    }
    finally {
        foreach ($comObject in @($summary,$database,$installer)) {
            if ($null -ne $comObject -and [System.Runtime.InteropServices.Marshal]::IsComObject($comObject)) {
                try { [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($comObject) } catch {}
            }
        }
    }
}

function Inspect-WintainiumArtifactStaticArchitecture {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path,[string]$Format)

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        return [pscustomobject][ordered]@{ IsSuccessful=$false; Status='Unresolved'; ReasonCode='ArtifactMissing'; Path=$Path; SHA256=$null; Authenticode=$null; Format=$Format; OuterArchitecture='unknown'; PayloadArchitectures=@(); ResolvedArchitecture=$null; Inspector='native-static'; Reason='Artifact file is missing.' }
    }
    $resolvedFormat = ([string]$Format).Trim().ToLowerInvariant()
    if ([string]::IsNullOrWhiteSpace($resolvedFormat)) { $resolvedFormat=[System.IO.Path]::GetExtension($Path).TrimStart('.').ToLowerInvariant() }
    $hash = $null
    try { $hash=(Get-FileHash -LiteralPath $Path -Algorithm SHA256 -ErrorAction Stop).Hash.ToUpperInvariant() } catch {}
    $signature = Get-WintainiumStaticAuthenticodeEvidence -Path $Path
    $outer = 'unknown'
    $payloadArchitectures = @()
    $resolvedArchitecture = $null
    $inspector = 'native-static'
    $status = 'Unresolved'
    $reasonCode = 'ArchitectureEvidenceInsufficient'
    $reason = 'Static inspection did not find enough evidence to resolve payload architecture.'

    if ($resolvedFormat -eq 'exe' -or [System.IO.Path]::GetExtension($Path) -ieq '.exe') {
        $outer = Get-WintainiumPortableExecutableArchitecture -Path $Path
        $inspector='native-pe-header'
        $reason='The PE header establishes the outer executable architecture only; it does not establish the installed payload architecture.'
    }
    elseif ($resolvedFormat -eq 'msi' -or [System.IO.Path]::GetExtension($Path) -ieq '.msi') {
        $msiEvidence=Get-WintainiumMsiStaticArchitecture -Path $Path
        $inspector=$msiEvidence.Inspector
        $payloadArchitectures=@($msiEvidence.Architecture)
        if ($msiEvidence.Status -eq 'Resolved' -and $msiEvidence.Architecture -in @('x86','x64','arm64')) {
            $resolvedArchitecture=[string]$msiEvidence.Architecture
            $status='Resolved'
            $reasonCode='MsiPackageArchitectureResolved'
            $reason=[string]$msiEvidence.Reason
        } else { $reason=[string]$msiEvidence.Reason }
    }
    elseif ($resolvedFormat -eq 'zip' -or [System.IO.Path]::GetExtension($Path) -ieq '.zip') {
        $inspector='native-zip-pe-scan'
        try {
            Add-Type -AssemblyName System.IO.Compression -ErrorAction Stop
            $archive=[System.IO.Compression.ZipFile]::OpenRead($Path)
            $machines=[System.Collections.Generic.List[string]]::new()
            $unknownBinaryCount=0
            $entryCount=0
            $inspectionBudget=33554432
            $scanComplete=$true
            try {
                foreach ($entry in $archive.Entries) {
                    $entryCount++
                    if ($entryCount -gt 2048) { throw 'ZIP entry count exceeds static-inspection limit.' }
                    $extension=[System.IO.Path]::GetExtension($entry.FullName).ToLowerInvariant()
                    if ($extension -notin @('.exe','.dll','.sys','.ocx')) { continue }
                    if ($inspectionBudget -le 0) { $scanComplete=$false; break }
                    $entryStream=$null
                    $memory=$null
                    try {
                        $entryStream=$entry.Open()
                        $memory=[System.IO.MemoryStream]::new()
                        $buffer=[byte[]]::new(4096)
                        while ($memory.Length -lt 1048576 -and $inspectionBudget -gt 0) {
                            $read=$entryStream.Read($buffer,0,[int][Math]::Min($buffer.Length,$inspectionBudget))
                            if ($read -le 0) { break }
                            $memory.Write($buffer,0,$read)
                            $inspectionBudget-=$read
                        }
                        if ($inspectionBudget -le 0) { $scanComplete=$false }
                        $memory.Position=0
                        $architecture=Get-WintainiumPortableExecutableArchitectureFromStream -Stream $memory
                        if ($architecture -ne 'unknown') { $machines.Add($architecture) }
                        else { $unknownBinaryCount++ }
                    } finally {
                        if ($null -ne $memory) { $memory.Dispose() }
                        if ($null -ne $entryStream) { $entryStream.Dispose() }
                    }
                }
            } finally { $archive.Dispose() }
            $unique=@($machines | Sort-Object -Unique)
            $payloadArchitectures=$unique
            if (-not $scanComplete) {
                $reasonCode='InspectionLimitExceeded'
                $reason='The ZIP scan reached its bounded inspection budget; architecture cannot be resolved from an incomplete scan.'
            } elseif ($unknownBinaryCount -gt 0) {
                $reasonCode='UnrecognizedPayloadBinary'
                $reason='At least one executable payload entry did not contain a recognized PE architecture; package architecture remains unresolved.'
            } elseif ($unique.Count -eq 1) {
                $resolvedArchitecture=[string]$unique[0]
                $status='Resolved'
                $reasonCode='ZipPayloadArchitectureResolved'
                $reason='All inspected PE payload files report the same architecture.'
            } elseif ($unique.Count -gt 1) {
                $reasonCode='MixedPayloadArchitectures'
                $reason='The ZIP contains PE payloads with conflicting architectures; package architecture remains unresolved.'
            } else {
                $reason='The ZIP contains no identifiable PE payload architecture within static-inspection limits.'
            }
        } catch {
            $reasonCode='StaticInspectionFailed'
            $reason='ZIP static inspection failed or the archive was malformed.'
        }
    }
    [pscustomobject][ordered]@{
        IsSuccessful=($status -eq 'Resolved')
        Status=$status
        ReasonCode=$reasonCode
        Path=$Path
        SHA256=$hash
        Authenticode=$signature
        Format=$resolvedFormat
        OuterArchitecture=$outer
        PayloadArchitectures=@($payloadArchitectures)
        ResolvedArchitecture=$resolvedArchitecture
        Inspector=$inspector
        Reason=$reason
    }
}

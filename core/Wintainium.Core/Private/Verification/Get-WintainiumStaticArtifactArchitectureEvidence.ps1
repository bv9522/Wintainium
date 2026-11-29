function Get-WintainiumPortableExecutableArchitectureFromStream {
    [CmdletBinding()]
    param([Parameter(Mandatory)][System.IO.Stream]$Stream)
    $position=if($Stream.CanSeek){$Stream.Position}else{0};$reader=$null
    try {
        if(-not $Stream.CanSeek -or $Stream.Length -lt 64){return 'unknown'}
        $reader=[System.IO.BinaryReader]::new($Stream,[System.Text.Encoding]::ASCII,$true)
        $Stream.Position=0
        if($reader.ReadUInt16() -ne 0x5A4D){return 'unknown'}
        $Stream.Position=0x3C;$offset=[int64]$reader.ReadInt32()
        if($offset -lt 0 -or $offset -gt ($Stream.Length-6) -or $offset -gt 1048576){return 'unknown'}
        $Stream.Position=$offset
        if($reader.ReadUInt32() -ne 0x00004550){return 'unknown'}
        switch ([int]$reader.ReadUInt16()) {
            0x014C { return 'x86' }
            0x8664 { return 'x64' }
            0xAA64 { return 'arm64' }
            default { return 'unknown' }
        }
    } catch {return 'unknown'}
    finally {if($null -ne $reader){$reader.Dispose()};if($Stream.CanSeek){try{$Stream.Position=$position}catch{}}}
}

function Get-WintainiumStaticAuthenticodeEvidence {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path)
    if(-not (Get-Command Get-AuthenticodeSignature -ErrorAction SilentlyContinue)){
        return [pscustomobject][ordered]@{Available=$false;Status='Unavailable';SignerSubject=$null;SignerThumbprint=$null;SignatureType=$null;Message='Authenticode inspection is unavailable.'}
    }
    try {
        $sig=Get-AuthenticodeSignature -LiteralPath $Path -ErrorAction Stop;$cert=$sig.SignerCertificate
        [pscustomobject][ordered]@{Available=$true;Status=[string]$sig.Status;SignerSubject=if($cert){[string]$cert.Subject}else{$null};SignerThumbprint=if($cert){[string]$cert.Thumbprint}else{$null};SignatureType=if($sig.PSObject.Properties['SignatureType']){[string]$sig.SignatureType}else{$null};Message=[string]$sig.StatusMessage}
    } catch {[pscustomobject][ordered]@{Available=$true;Status='InspectionError';SignerSubject=$null;SignerThumbprint=$null;SignatureType=$null;Message='Authenticode inspection failed.'}}
}

function Resolve-WintainiumMsiTemplateArchitecture {
    [CmdletBinding()]
    param([AllowNull()][string]$Template)
    $platform=if([string]::IsNullOrWhiteSpace($Template)){''}else{($Template -split ';',2)[0].Trim()}
    switch -Regex ($platform) {
        '^(Intel|x86)
}

function Get-WintainiumMsiStaticArchitecture {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path)
    if(-not $IsWindows -and $env:OS -ne 'Windows_NT'){
        return [pscustomobject][ordered]@{Status='Unavailable';Architecture='unknown';Template=$null;Inspector='msi-summary';Reason='Windows Installer static metadata inspection is Windows-only.'}
    }
    $installer=$null;$database=$null;$summary=$null
    try {
        $installer=New-Object -ComObject WindowsInstaller.Installer
        $database=$installer.OpenDatabase($Path,0) # Read-only. No install/custom action execution.
        $summary=$database.SummaryInformation(0);$template=[string]$summary.Property(7)
        $architecture=Resolve-WintainiumMsiTemplateArchitecture -Template $template
        $status=if($architecture -in @('x86','x64','arm64')){'Resolved'}else{'Unresolved'}
        [pscustomobject][ordered]@{Status=$status;Architecture=$architecture;Template=$template;Inspector='msi-summary';Reason=if($status -eq 'Resolved'){'Architecture read from MSI Summary Information Template.'}else{'MSI summary metadata does not identify a supported architecture.'}}
    } catch {[pscustomobject][ordered]@{Status='Unresolved';Architecture='unknown';Template=$null;Inspector='msi-summary';Reason='MSI static metadata could not be read.'}}
    finally {foreach($obj in @($summary,$database,$installer)){if($null -ne $obj -and [System.Runtime.InteropServices.Marshal]::IsComObject($obj)){try{[void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($obj)}catch{}}}}
}
 { return 'x86' }
        '^(x64|AMD64)
}

function Get-WintainiumMsiStaticArchitecture {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path)
    if(-not $IsWindows -and $env:OS -ne 'Windows_NT'){
        return [pscustomobject][ordered]@{Status='Unavailable';Architecture='unknown';Template=$null;Inspector='msi-summary';Reason='Windows Installer static metadata inspection is Windows-only.'}
    }
    $installer=$null;$database=$null;$summary=$null
    try {
        $installer=New-Object -ComObject WindowsInstaller.Installer
        $database=$installer.OpenDatabase($Path,0) # Read-only. No install/custom action execution.
        $summary=$database.SummaryInformation(0);$template=[string]$summary.Property(7)
        $architecture=Resolve-WintainiumMsiTemplateArchitecture -Template $template
        $status=if($architecture -in @('x86','x64','arm64')){'Resolved'}else{'Unresolved'}
        [pscustomobject][ordered]@{Status=$status;Architecture=$architecture;Template=$template;Inspector='msi-summary';Reason=if($status -eq 'Resolved'){'Architecture read from MSI Summary Information Template.'}else{'MSI summary metadata does not identify a supported architecture.'}}
    } catch {[pscustomobject][ordered]@{Status='Unresolved';Architecture='unknown';Template=$null;Inspector='msi-summary';Reason='MSI static metadata could not be read.'}}
    finally {foreach($obj in @($summary,$database,$installer)){if($null -ne $obj -and [System.Runtime.InteropServices.Marshal]::IsComObject($obj)){try{[void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($obj)}catch{}}}}
}
 { return 'x64' }
        '^(Arm64)
}

function Get-WintainiumMsiStaticArchitecture {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path)
    if(-not $IsWindows -and $env:OS -ne 'Windows_NT'){
        return [pscustomobject][ordered]@{Status='Unavailable';Architecture='unknown';Template=$null;Inspector='msi-summary';Reason='Windows Installer static metadata inspection is Windows-only.'}
    }
    $installer=$null;$database=$null;$summary=$null
    try {
        $installer=New-Object -ComObject WindowsInstaller.Installer
        $database=$installer.OpenDatabase($Path,0) # Read-only. No install/custom action execution.
        $summary=$database.SummaryInformation(0);$template=[string]$summary.Property(7)
        $architecture=Resolve-WintainiumMsiTemplateArchitecture -Template $template
        $status=if($architecture -in @('x86','x64','arm64')){'Resolved'}else{'Unresolved'}
        [pscustomobject][ordered]@{Status=$status;Architecture=$architecture;Template=$template;Inspector='msi-summary';Reason=if($status -eq 'Resolved'){'Architecture read from MSI Summary Information Template.'}else{'MSI summary metadata does not identify a supported architecture.'}}
    } catch {[pscustomobject][ordered]@{Status='Unresolved';Architecture='unknown';Template=$null;Inspector='msi-summary';Reason='MSI static metadata could not be read.'}}
    finally {foreach($obj in @($summary,$database,$installer)){if($null -ne $obj -and [System.Runtime.InteropServices.Marshal]::IsComObject($obj)){try{[void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($obj)}catch{}}}}
}
 { return 'arm64' }
        '^(Intel64|IA64)
}

function Get-WintainiumMsiStaticArchitecture {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path)
    if(-not $IsWindows -and $env:OS -ne 'Windows_NT'){
        return [pscustomobject][ordered]@{Status='Unavailable';Architecture='unknown';Template=$null;Inspector='msi-summary';Reason='Windows Installer static metadata inspection is Windows-only.'}
    }
    $installer=$null;$database=$null;$summary=$null
    try {
        $installer=New-Object -ComObject WindowsInstaller.Installer
        $database=$installer.OpenDatabase($Path,0) # Read-only. No install/custom action execution.
        $summary=$database.SummaryInformation(0);$template=[string]$summary.Property(7)
        $architecture=Resolve-WintainiumMsiTemplateArchitecture -Template $template
        $status=if($architecture -in @('x86','x64','arm64')){'Resolved'}else{'Unresolved'}
        [pscustomobject][ordered]@{Status=$status;Architecture=$architecture;Template=$template;Inspector='msi-summary';Reason=if($status -eq 'Resolved'){'Architecture read from MSI Summary Information Template.'}else{'MSI summary metadata does not identify a supported architecture.'}}
    } catch {[pscustomobject][ordered]@{Status='Unresolved';Architecture='unknown';Template=$null;Inspector='msi-summary';Reason='MSI static metadata could not be read.'}}
    finally {foreach($obj in @($summary,$database,$installer)){if($null -ne $obj -and [System.Runtime.InteropServices.Marshal]::IsComObject($obj)){try{[void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($obj)}catch{}}}}
}
 { return 'ia64' }
        default { return 'unknown' }
    }
}

function Get-WintainiumMsiStaticArchitecture {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path)
    if(-not $IsWindows -and $env:OS -ne 'Windows_NT'){
        return [pscustomobject][ordered]@{Status='Unavailable';Architecture='unknown';Template=$null;Inspector='msi-summary';Reason='Windows Installer static metadata inspection is Windows-only.'}
    }
    $installer=$null;$database=$null;$summary=$null
    try {
        $installer=New-Object -ComObject WindowsInstaller.Installer
        $database=$installer.OpenDatabase($Path,0) # Read-only. No install/custom action execution.
        $summary=$database.SummaryInformation(0);$template=[string]$summary.Property(7)
        $architecture=Resolve-WintainiumMsiTemplateArchitecture -Template $template
        $status=if($architecture -in @('x86','x64','arm64')){'Resolved'}else{'Unresolved'}
        [pscustomobject][ordered]@{Status=$status;Architecture=$architecture;Template=$template;Inspector='msi-summary';Reason=if($status -eq 'Resolved'){'Architecture read from MSI Summary Information Template.'}else{'MSI summary metadata does not identify a supported architecture.'}}
    } catch {[pscustomobject][ordered]@{Status='Unresolved';Architecture='unknown';Template=$null;Inspector='msi-summary';Reason='MSI static metadata could not be read.'}}
    finally {foreach($obj in @($summary,$database,$installer)){if($null -ne $obj -and [System.Runtime.InteropServices.Marshal]::IsComObject($obj)){try{[void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($obj)}catch{}}}}
}

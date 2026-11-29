function Inspect-WintainiumArtifactStaticArchitecture {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path,[string]$Format)

    if(-not (Test-Path -LiteralPath $Path -PathType Leaf)){
        return [pscustomobject][ordered]@{IsSuccessful=$false;Status='Unresolved';ReasonCode='ArtifactMissing';Path=$Path;SHA256=$null;Authenticode=$null;Format=$Format;OuterArchitecture='unknown';PayloadArchitectures=@();ResolvedArchitecture=$null;Inspector='native-static';Reason='Artifact file is missing.'}
    }
    $format=([string]$Format).Trim().ToLowerInvariant()
    if([string]::IsNullOrWhiteSpace($format)){$format=[IO.Path]::GetExtension($Path).TrimStart('.').ToLowerInvariant()}
    $hash=$null;try{$hash=(Get-FileHash -LiteralPath $Path -Algorithm SHA256 -ErrorAction Stop).Hash.ToUpperInvariant()}catch{}
    $signature=Get-WintainiumStaticAuthenticodeEvidence -Path $Path
    $outer='unknown';$payload=@();$resolved=$null;$inspector='native-static';$status='Unresolved';$reasonCode='ArchitectureEvidenceInsufficient'
    $reason='Static inspection did not establish package architecture.'

    if($format -eq 'exe' -or [IO.Path]::GetExtension($Path) -ieq '.exe'){
        $stream=$null
        try{$stream=[IO.File]::OpenRead($Path);$outer=Get-WintainiumPortableExecutableArchitectureFromStream -Stream $stream}finally{if($null -ne $stream){$stream.Dispose()}}
        $inspector='native-pe-header';$reason='PE header establishes outer executable architecture only, not installed payload architecture.'
    } elseif($format -eq 'msi' -or [IO.Path]::GetExtension($Path) -ieq '.msi'){
        $evidence=Get-WintainiumMsiStaticArchitecture -Path $Path;$inspector=$evidence.Inspector;$payload=@($evidence.Architecture);$reason=$evidence.Reason
        if($evidence.Status -eq 'Resolved' -and $evidence.Architecture -in @('x86','x64','arm64')){
            $resolved=[string]$evidence.Architecture;$status='Resolved';$reasonCode='MsiPackageArchitectureResolved'
        }
    } elseif($format -eq 'zip' -or [IO.Path]::GetExtension($Path) -ieq '.zip'){
        $inspector='native-zip-pe-scan'
        try{
            Add-Type -AssemblyName System.IO.Compression -ErrorAction Stop
            $archive=[System.IO.Compression.ZipFile]::OpenRead($Path)
            $machines=[Collections.Generic.List[string]]::new();$unknownBinaryCount=0;$entries=0;$budget=33554432;$complete=$true
            try{
                foreach($entry in $archive.Entries){
                    $entries++;if($entries -gt 2048){throw 'ZIP entry count exceeds static inspection limit.'}
                    $ext=[IO.Path]::GetExtension($entry.FullName).ToLowerInvariant()
                    if($ext -notin @('.exe','.dll','.sys','.ocx')){continue}
                    if($budget -le 0){$complete=$false;break}
                    $entryStream=$null;$memory=$null
                    try{
                        $entryStream=$entry.Open();$memory=[IO.MemoryStream]::new();$buffer=[byte[]]::new(4096)
                        while($memory.Length -lt 1048576 -and $budget -gt 0){
                            $read=$entryStream.Read($buffer,0,[int][Math]::Min($buffer.Length,$budget));if($read -le 0){break}
                            $memory.Write($buffer,0,$read);$budget-=$read
                        }
                        if($budget -le 0){$complete=$false}
                        $memory.Position=0;$arch=Get-WintainiumPortableExecutableArchitectureFromStream -Stream $memory
                        if($arch -ne 'unknown'){$machines.Add($arch)}else{$unknownBinaryCount++}
                    }finally{if($null -ne $memory){$memory.Dispose()};if($null -ne $entryStream){$entryStream.Dispose()}}
                }
            }finally{$archive.Dispose()}
            $unique=@($machines|Sort-Object -Unique);$payload=$unique
            if(-not $complete){$reasonCode='InspectionLimitExceeded';$reason='The ZIP scan reached its bounded budget; architecture is unresolved from incomplete evidence.'}
            elseif($unknownBinaryCount -gt 0){$reasonCode='UnrecognizedPayloadBinary';$reason='A candidate executable payload did not have a recognized PE architecture.'}
            elseif($unique.Count -eq 1){$resolved=[string]$unique[0];$status='Resolved';$reasonCode='ZipPayloadArchitectureResolved';$reason='All inspected PE payloads report the same architecture.'}
            elseif($unique.Count -gt 1){$reasonCode='MixedPayloadArchitectures';$reason='The ZIP contains conflicting PE payload architectures.'}
            else{$reason='No identifiable PE payload architecture was found within inspection limits.'}
        }catch{$reasonCode='StaticInspectionFailed';$reason='ZIP static inspection failed or the archive was malformed.'}
    }
    [pscustomobject][ordered]@{IsSuccessful=($status -eq 'Resolved');Status=$status;ReasonCode=$reasonCode;Path=$Path;SHA256=$hash;Authenticode=$signature;Format=$format;OuterArchitecture=$outer;PayloadArchitectures=@($payload);ResolvedArchitecture=$resolved;Inspector=$inspector;Reason=$reason}
}

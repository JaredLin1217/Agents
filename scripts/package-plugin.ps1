. "$PSScriptRoot/agent-deployment.ps1"

function Get-PackageMap([string]$Root){
    $map=[ordered]@{}
    foreach($entry in Get-DeploymentEntries $Root){
        $relative=$entry.source -replace '^\.agents/skills/','skills/'
        $map[$relative]=$entry.source
    }
    foreach($rel in 'agents.json','LICENSE','NOTICE','docs/agents/deployment.json','docs/runbooks/migration.md','docs/runbooks/rollback.md',
        'schemas/deployment.schema.json','schemas/project.schema.json','schemas/plugin.schema.json','scripts/package-plugin.ps1','scripts/agent-release.ps1','schemas/release-evidence.schema.json',
        'migrations/v5/import.ps1','migrations/v5/catalog.json','migrations/v5/schemas/managed.schema.json','migrations/v5/schemas/task-state.schema.json',
        'migrations/v5/schemas/knowledge.schema.json','migrations/v5/schemas/runtime-artifact.schema.json','migrations/v5/schemas/validation-report.schema.json'){
        $map[$rel]=$rel
    }
    foreach($rel in 'plugin.json','README.md','skills/onboarding/SKILL.md','skills/migration/SKILL.md'){
        $map[$rel]="plugins/agents-governance/$rel"
    }
    return $map
}
function Sync-AgentPlugin([string]$Root,[switch]$Check){
    $map=Get-PackageMap $Root
    $plugin=Resolve-SafePath $Root 'plugins/agents-governance'
    $version=Get-AgentVersion $Root
    $index=Read-AgentJson (Resolve-SafePath $Root '.agents/plugins/marketplace.json')
    if($index.plugins.Count -ne 1 -or $index.plugins[0].source.path -cne './plugins/agents-governance' -or
       $index.plugins[0].source.source -ne 'local' -or $index.plugins[0].policy.installation -ne 'AVAILABLE' -or
       $index.plugins[0].policy.authentication -ne 'ON_INSTALL' -or -not $index.plugins[0].category){throw 'Bad marketplace entry.'}
    $manifest=Read-AgentJson (Resolve-SafePath $plugin 'plugin.json') (Resolve-SafePath $Root 'schemas/plugin.schema.json')
    if($manifest.version -ne $version -and -not $Check){
        $manifest.version=$version
        Write-AgentJson (Join-Path $plugin 'plugin.json') $manifest -Root $Root
    }
    if($manifest.version -ne $version -or $manifest.name -ne $index.plugins[0].name -or
        $manifest.extensions.'com.openai'.onboardingSkill -cne './skills/onboarding/SKILL.md' -or $manifest.extensions.'com.openai'.Contains('hooks')){throw 'Plugin metadata drift.'}
    foreach($relative in $map.Keys){
        $source=Resolve-SafePath $Root $map[$relative]
        $target=Resolve-SafePath $plugin $relative
        if(-not [IO.File]::Exists($source)){throw "Missing release source: $relative"}
        if((Get-AgentHash $source) -ne (Get-AgentHash $target)){
            if($Check){throw "Package drift: $relative"}
            [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($target))|Out-Null
            [IO.File]::Copy($source,$target,$true)
        }
        if($relative -match '^skills/([^/]+)/SKILL.md$'){
            $name=$Matches[1]
            if([IO.File]::ReadAllText($target) -notmatch "(?m)^---\r?\nname: $name\r?\ndescription: [^\r\n]+\r?\n---"){throw 'Invalid skill metadata.'}
        }
        if([IO.File]::ReadAllText($target) -match '(?i)(-----BEGIN (RSA |OPENSSH )?PRIVATE KEY-----|sk-(proj-)?[a-z0-9_-]{38,})'){throw "Sensitive file: $relative"}
    }
    $actual=@((Get-RuntimeFootprint $Root 'plugins/agents-governance' -PathsOnly).items|Where-Object kind -eq file|ForEach-Object {$_.path.Substring('plugins/agents-governance/'.Length)})
    if(@(Compare-Object @($map.Keys) $actual -CaseSensitive).Count){throw 'Unexpected file in plugin tree.'}
    return @{status='synchronized';files=$actual.Count;version=$version}
}
function Write-AgentZip([string]$Directory,[string]$Path,[string[]]$Files){
    [Array]::Sort($Files,[StringComparer]::Ordinal)
    $stream=[IO.File]::Open($Path,[IO.FileMode]::CreateNew)
    try{
        $zip=[IO.Compression.ZipArchive]::new($stream,[IO.Compression.ZipArchiveMode]::Create,$true)
        try{
            foreach($relative in $Files){
                $file=Resolve-SafePath $Directory $relative
                $entry=$zip.CreateEntry($relative,[IO.Compression.CompressionLevel]::NoCompression)
                $entry.LastWriteTime=[DateTimeOffset]::Parse('1980-01-01T00:00:00Z')
                $entry.ExternalAttributes=if($relative -eq 'bin/agents'){493 -shl 16}else{420 -shl 16}
                $out=$entry.Open()
                try{$bytes=[IO.File]::ReadAllBytes($file);$out.Write($bytes,0,$bytes.Length)}finally{$out.Dispose()}
            }
        }finally{$zip.Dispose()}
    }finally{$stream.Dispose()}
    # Normalize ZIP creator host and version across Windows, macOS and Linux.
    $raw=[IO.File]::ReadAllBytes($Path)
    $eocd=$raw.Length-22
    if([BitConverter]::ToUInt32($raw,$eocd) -ne 0x06054b50){throw 'Unexpected ZIP end record.'}
    $offset=[int][BitConverter]::ToUInt32($raw,$eocd+16)
    foreach($file in $Files){
        if([BitConverter]::ToUInt32($raw,$offset) -ne 0x02014b50){throw 'Invalid ZIP directory.'}
        $raw[$offset+4]=20;$raw[$offset+5]=3
        $offset+=46+[BitConverter]::ToUInt16($raw,$offset+28)+[BitConverter]::ToUInt16($raw,$offset+30)+[BitConverter]::ToUInt16($raw,$offset+32)
    }
    if($offset -ne $eocd){throw 'Unexpected ZIP directory size.'}
    [IO.File]::WriteAllBytes($Path,$raw)
}
function New-AgentPackage([string]$Root){
    $status=Sync-AgentPlugin $Root -Check
    $run=New-AgentRun $Root 'Deterministic release archives' 'package'
    $success=$false
    try{
        $asset=Register-AgentArtifact $Root $run.id "$($run.path)/release" package 'Plugin, checksums and separate opt-in hooks'
        $folder=Resolve-SafePath $Root $asset.path
        $files=@();$version=$status.version
        foreach($name in 'governance','hooks'){
            $base="agents-$name-$version"
            $archive=Join-Path $folder "$base.zip"
            if($name -eq 'governance'){
                Write-AgentZip (Resolve-SafePath $Root 'plugins/agents-governance') $archive @((Get-PackageMap $Root).Keys)
            }else{
                Write-AgentZip $Root $archive @('docs/templates/codex-hooks.json','docs/runbooks/hooks.md','LICENSE','NOTICE')
            }
            $hash=Get-AgentHash $archive
            [IO.File]::WriteAllText((Join-Path $folder "$base.sha256"),"$hash  $base.zip"+[char]10)
            $files+=@([ordered]@{name="$base.zip";sha256=$hash})
        }
        $success=$true
        return @{schema_version='agents-package/v6';version=$version;path=$asset.path;artifacts=$files;run_id=$run.id;artifact_id=$asset.id}
    }finally{$null=Complete-AgentRun $Root $run.id $(if($success){'completed'}else{'failed'})}
}

# The only reader for the previous generation. Old trees stay byte-for-byte in place.
function Test-OldOwnership([string]$Root,$Manifest,[hashtable]$Checkout){
    $catalog=Read-AgentJson "$PSScriptRoot/catalog.json"
    $key=if($Manifest.layout -eq 'root-layout'){'root'}else{'dot'}
    if($Manifest.version -notmatch '^5\.' -or $Manifest.schema_version -ne 'agents-managed/v5'){throw 'Unsupported migration input.'}
    foreach($entry in $Manifest.files){
        $ref=$catalog[$entry.source]
        if(-not $ref -or $ref[$key] -cne $entry.path){throw "Unrecognized previous destination: $($entry.path)"}
        $file=Resolve-SafePath $Root $entry.path
        if(-not (Test-CheckoutHash $Root $entry.path $entry.sha256 $Checkout)){throw "Modified previous file: $($entry.path)"}
        $blob=[string](Invoke-AgentGit $Root @('hash-object','--no-filters','--',$entry.path))
        if($blob -notin $ref.blobs -and (Get-AgentHash $file) -cne $entry.sha256 -and
           (Get-CheckoutTextHash $Root $entry.path $Checkout) -ceq $entry.sha256){
            $blob=$Checkout.textIndex[$entry.path]
        }
        if($blob -notin $ref.blobs -and $entry.source -eq 'bin/agents.cmd'){
            $bytes=[IO.File]::ReadAllText($file).Replace(([string][char]13+[char]10),[string][char]10)
            $data=[Text.Encoding]::UTF8.GetBytes($bytes)
            $prefix=[Text.Encoding]::ASCII.GetBytes("blob $($data.Length)"+[char]0)
            $blob=[Convert]::ToHexString([Security.Cryptography.SHA1]::HashData([byte[]]($prefix+$data))).ToLowerInvariant()
        }
        if($blob -notin $ref.blobs){throw "File is outside the reviewed predecessor catalog: $($entry.path)"}
    }
    if('AGENTS.md' -notin $Manifest.files.path){throw 'Missing predecessor rules.'}
}

function Test-PreviousTaskResidue([string]$Root,[string]$RunPath,$Pending){
    # A 6.0.0 rollback could leave an empty task directory. Reuse it only
    # for the very same import, with a verified rolled-back transaction.
    foreach($items in $Pending.Values){
        $files=Get-ImportedTaskFiles $Root $items
        $first="$RunPath/task/revision-1.json"
        if(-not $files.Contains($first)){continue}
        foreach($pointer in Get-ChildItem -LiteralPath (Get-RuntimePath $Root 'ledger/deployments') -Filter 'deploy-*.json' -File -ErrorAction SilentlyContinue){
            $info=Get-JournalInfo $Root $pointer.BaseName
            $j=$info.journal
            if($j.status -ne 'rolled_back' -or $RunPath -cnotin @(Get-ImportedTaskRoots $j)){continue}
            $written=@{}
            foreach($entry in $j.entries){if($entry.before -eq 'missing'){$written[$entry.path]=$entry.after}}
            foreach($file in $files.Keys){
                if($written[$file] -cne (Get-BytesHash $files[$file])){throw 'Original task no longer matches the rollback journal.'}
            }
            Assert-ImportedTaskTree $Root $RunPath $j -Empty
            return $true
        }
    }
    return $false
}
function Get-PreviousState([string]$Root,[switch]$Provider) {
    $base=Resolve-SafePath $Root '.agents/runtime'
    $warnings=[Collections.Generic.List[string]]::new()
    $extra=@();$artifacts=@{};$runs=@{};$snapshots=[ordered]@{};$changes=[ordered]@{}
    $tasks=@();$pending=@{};$knowledge=@{}
    foreach($part in 'ledger','state'){
        foreach($d in Get-ChildItem -LiteralPath (Join-Path $base $part) -Force -ErrorAction SilentlyContinue){
            if($d.Name -eq 'v6'){continue}
            $rel="$part/$($d.Name)"
            if($rel -notin @('ledger/artifacts','ledger/runs','ledger/deployments','ledger/writes','ledger/events','state/locks','state/staging','state/hooks','state/tasks','state/memory-index.json')){throw "Unrecognized prior state $rel"}
            $null=Resolve-SafePath $Root ".agents/runtime/$rel"
            $extra+=$rel
            if($rel -in @('state/locks','state/staging') -and @(Get-ChildItem -LiteralPath $d.FullName -Force).Count){throw "Unresolved $rel"}
        }
    }
    foreach($node in Get-ChildItem -LiteralPath $base -Force -ErrorAction SilentlyContinue) {
        if($node.Name -in @('runs','state','ledger')){continue}
        if($node.Name -eq 'tests' -and $node.PSIsContainer -and -not @(Get-ChildItem -LiteralPath (Resolve-SafePath $Root '.agents/runtime/tests') -Force).Count){$extra+='tests';continue}
        throw "Unknown runtime path: $($node.Name)"
    }
    foreach($type in 'runs','artifacts'){
        foreach($file in Get-ChildItem -LiteralPath (Join-Path $base "ledger/$type") -File -ErrorAction SilentlyContinue){
            $relative=".agents/runtime/ledger/$type/$($file.Name)"
            $path=Resolve-SafePath $Root $relative
            $snapshots[$relative]=Get-AgentHash $path
            $record=Read-AgentJson $path
            if($record.id -cne $file.BaseName){throw 'Inconsistent prior ownership.'}
            if($type -eq 'runs'){
                if($record.id -notmatch '^run-[a-f0-9]{32}$' -or $record.path -cne ".agents/runtime/runs/$($record.id)" -or $record.schema_version -ne 'agents-run/v5'){throw 'Unknown prior run.'}
                $runs[$record.id]=$record
            }else{
                if(-not $runs[$record.run_id] -or $record.path -notlike ".agents/runtime/runs/$($record.run_id)/*"){throw 'Unowned prior payload.'}
                $null=Resolve-SafePath $Root $record.path
                $null=Read-AgentJson $path "$PSScriptRoot/schemas/runtime-artifact.schema.json"
                $artifacts[$record.id]=$record
                if($record.status -in @('active','failed','interrupted')){$warnings.Add("Preserved $($record.status) $($record.id)")}
                if($record.category -eq 'backup' -and $record.status -ne 'deleted'){
                    $journal=Resolve-SafePath $Root "$($record.path)/journal.json"
                    if(Test-Path -LiteralPath $journal){
                        $j=Read-AgentJson $journal
                        if($j.status -eq 'applying'){throw 'Resolve open deployment before migration.'}
                        $snapshots[$journal.Substring($Root.Length+1).Replace('\','/')]=Get-AgentHash $journal
                    }
                    if(-not(Test-RuntimeArtifactFootprint $record (Get-RuntimeFootprint $Root $record.path))){throw 'Prior backup integrity failure.'}
                }
            }
        }
    }
    foreach($file in Get-ChildItem -LiteralPath (Join-Path $base 'state/tasks') -File -ErrorAction SilentlyContinue) {
        $relative=".agents/runtime/state/tasks/$($file.Name)"
        $path=Resolve-SafePath $Root $relative
        $pointer=Read-AgentJson $path
        $snapshots[$relative]=Get-AgentHash $path
        $owner=$artifacts[$pointer.artifact_id]
        if(-not $owner -or $pointer.schema_version -ne 'agents-task-pointer/v5' -or $pointer.id -cne $file.BaseName -or $owner.task_id -ne $pointer.id -or $pointer.base_path -cne $owner.path -or $pointer.path -cne "$($owner.path)/revision-$($pointer.revision).json"){throw 'Invalid task ownership.'}
        if($pointer.status -ne $owner.status){$warnings.Add("Review task/ledger mismatch: $($pointer.id)");continue}
        $items=@()
        foreach($i in 1..$pointer.revision){
            $rel="$($pointer.base_path)/revision-$i.json"
            $src=Resolve-SafePath $Root $rel
            $state=Read-AgentJson $src "$PSScriptRoot/schemas/task-state.schema.json"
            $hash=Get-AgentHash $src
            $snapshots[$rel]=$hash
            if($state.id -cne $pointer.id -or $state.revision -ne $i -or ($i -eq $pointer.revision -and ($pointer.sha256 -ne $hash -or $pointer.status -ne $state.status))){throw 'Inconsistent task revision.'}
            foreach($receipt in $state.validation_receipts){
                $rp=Resolve-SafePath $Root $receipt.path
                if($receipt.path -notmatch '^\.agents/runtime/runs/run-[a-f0-9]{32}/' -or (Get-AgentHash $rp) -ne $receipt.sha256){throw 'Previous receipt missing or changed.'}
                $report=Read-AgentJson $rp
                if($report.schema_version -eq 'agents-validation/v5'){
                    $null=Read-AgentJson $rp "$PSScriptRoot/schemas/validation-report.schema.json"
                } elseif($pointer.status -ne 'completed'){throw 'Active receipt needs review before import.'}
                if($receipt.input_digest -ne $report.input_digest -or $report.result -ne $receipt.result){throw 'Receipt metadata mismatch.'}
                $snapshots[$receipt.path]=$receipt.sha256
            }
            $state.schema_version='agents-task/v6'
            $state.migrated_from=@{path=$rel;sha256=$hash}
            if($pointer.status -eq 'active' -and -not (Test-Json -Json ($state|ConvertTo-Json -Depth 80) -SchemaFile "$PSScriptRoot/../../schemas/task-state.schema.json")){throw 'Converted task requires review.'}
            $items+=@($state)
        }
        $tasks+=@($pointer.id)
        if($pointer.status -eq 'active'){$pending[$pointer.id]=$items}
    }
    foreach($folder in Get-ChildItem -LiteralPath (Join-Path $base 'runs') -Force -ErrorAction SilentlyContinue){
        $rel=".agents/runtime/runs/$($folder.Name)"
        $null=Resolve-SafePath $Root $rel
        if($runs[$folder.Name] -or (Test-Path -LiteralPath (Get-RuntimePath $Root "ledger/runs/$($folder.Name).json"))){continue}
        if($Provider -or -not $folder.PSIsContainer -or $folder.Name -cnotmatch '^run-[0-9a-f]{32}$' -or
           -not (Test-PreviousTaskResidue $Root $rel $pending)){throw 'Unregistered predecessor run.'}
        $warnings.Add("Reusing verified empty task directory after rollback: $rel")
        $snapshots[$rel]='verified-empty'
    }
    if(-not $Provider){
        $folder=Resolve-SafePath $Root 'docs/memory/entries'
        $retired=@{};$keys=@{}
        foreach($file in Get-ChildItem -LiteralPath $folder -File -Filter '*.json' -ErrorAction SilentlyContinue){
            $rel="docs/memory/entries/$($file.Name)"
            $src=Resolve-SafePath $Root $rel
            $entry=Read-AgentJson $src "$PSScriptRoot/schemas/knowledge.schema.json"
            if($entry.id -cne $file.BaseName -or $knowledge.ContainsKey($entry.id)){throw 'Ambiguous predecessor knowledge.'}
            $snapshots[$rel]=Get-AgentHash $src
            $entry.lineage=@{id=$entry.id;path=$rel;sha256=$snapshots[$rel];supersedes=$entry.supersedes;retracts=$entry.retracts}
            foreach($id in @($entry.supersedes)+@($entry.retracts)){$retired[$id]=$true}
            $knowledge[$entry.id]=$entry
        }
        $retiring=@{}
        foreach($f in (Read-AgentJson (Resolve-SafePath $Root '.agents/managed.json')).files){$retiring[$f.path]=$true}
        foreach($entry in $knowledge.Values){
            if($retired[$entry.id] -or $entry.status -ne 'active'){continue}
            if($keys[$entry.key]){throw 'Resolve conflicting knowledge before migration.'}
            $keys[$entry.key]=$true
            $entry.schema_version='agents-knowledge/v6'
            $entry.supersedes=@();$entry.retracts=@()
            if(@($entry.sources|Where-Object {$_.kind -eq 'official_document' -or ($_.Contains('path') -and $retiring[$_.path])}).Count -or -not(Test-KnowledgeSources $Root $entry)){
                $warnings.Add("Reverify knowledge: $($entry.id)");continue
            }
            if(-not (Test-Json -Json ($entry|ConvertTo-Json -Depth 80) -SchemaFile "$PSScriptRoot/../../schemas/knowledge.schema.json")){throw 'Converted knowledge requires review.'}
            $changes[".agents/memory/entries/$($entry.id).json"]=$entry
        }
    }
    $archive=[ordered]@{
        schema_version='agents-archive/v6';runs=@($runs.Keys|Sort-Object);extra=@($extra|Sort-Object)
        summary=@{artifacts=$artifacts.Count;tasks=$tasks.Count;knowledge=$knowledge.Count;review=@($warnings.ToArray());policy='Frozen in place. Never eligible for automatic deletion.'}
        snapshot_digest=(Get-TextHash (ConvertTo-AgentCanonicalJson $snapshots))
    }
    $changes['.agents/runtime/state/v6/archive.json']=$archive
    return @{changes=$changes;pending=$pending;summary=$archive.summary;digest=$archive.snapshot_digest}
}

function Get-ImportedTaskFiles([string]$Target,$Items){
    $latest=$Items[-1]
    Assert-RuntimeId $latest.id
    $token=(Get-TextHash ($latest.id+$latest.migrated_from.sha256)).Substring(0,32)
    $rid="run-$token";$aid="artifact-$token";$base=".agents/runtime/runs/$rid/task"
    $files=[ordered]@{}
    foreach($state in $Items){
        $path="$base/revision-$($state.revision).json"
        $files[$path]=Get-JsonBytes $state
    }
    $pointer=@{schema_version='agents-task-pointer/v6';id=$latest.id;revision=$latest.revision;path=$path;sha256=(Get-BytesHash $files[$path]);run_id=$rid;artifact_id=$aid;base_path=$base;status='active'}
    $run=@{schema_version='agents-run/v6';id=$rid;path=".agents/runtime/runs/$rid";creator='migration';purpose='Preserve active task';task_id=$latest.id;created_utc=$Items[0].updated_utc;completed_utc=$null;status='active'}
    $record=@{schema_version='agents-artifact/v6';id=$aid;run_id=$rid;task_id=$latest.id;creator='migration';purpose='Converted immutable revisions';category='task';path=$base;created_utc=$run.created_utc;completed_utc=$null;expires_utc=$null;status='active';sha256=(Get-TextHash 'active');items=@();dependencies=@();retain_reasons=@();deleted_utc=$null}
    $files[".agents/runtime/ledger/v6/runs/$rid.json"]=Get-JsonBytes $run
    $files[".agents/runtime/ledger/v6/artifacts/$aid.json"]=Get-JsonBytes $record
    $files[".agents/runtime/state/v6/tasks/$($latest.id).json"]=Get-JsonBytes $pointer
    return $files
}

. "$PSScriptRoot/agent-tasks.ps1"

$script:HoldingDeployLock=$false
function Assert-ManagedPath([string]$Path,[switch]$Migration){
    if($Path -cmatch '^(AGENTS\.md|\.agents/(\.gitignore|managed\.json|(bin|scripts|schemas|docs|templates|skills)/[a-zA-Z0-9_.\-/]+))$'){return}
    if($Migration -and $Path -cin @((Read-AgentJson "$PSScriptRoot/../migrations/v5/catalog.json").Values|ForEach-Object root)){return}
    throw "Protected or unowned deployment path: $Path"
}
function Get-DeploymentEntries([string]$Provider){
    $catalog=Read-AgentJson (Resolve-SafePath $Provider 'docs/agents/deployment.json') (Resolve-SafePath $Provider 'schemas/deployment.schema.json')
    $seen=@{};$sources=@{}
    foreach($file in $catalog.files){
        Assert-ManagedPath $file.path
        if($seen[$file.path] -or $sources[$file.source] -or $file.path -eq '.agents/managed.json'){throw 'Invalid or duplicate catalog mapping.'}
        $seen[$file.path]=$true;$sources[$file.source]=$true
        $src=$file.source
        if((Test-Path -LiteralPath (Join-Path $Provider 'plugin.json')) -and $src.StartsWith('.agents/skills/')){$src=$src.Substring(8)}
        $sha=Get-AgentHash (Resolve-SafePath $Provider $src)
        if($sha -eq 'missing'){throw "Missing payload: $src"}
        [ordered]@{source=$file.source;path=$file.path;sha256=$sha}
    }
    foreach($required in 'AGENTS.md','.agents/scripts/agents.ps1','.agents/.gitignore','.agents/schemas/managed.schema.json'){
        if(-not $seen[$required]){throw "Incomplete deployment: $required"}
    }
}
function Assert-Consumer([string]$Root){
    $manifest=Read-AgentJson (Resolve-SafePath $Root '.agents/managed.json') "$PSScriptRoot/../schemas/managed.schema.json"
    $seen=@{}
    $checkout=@{paths=$manifest.files.path}
    foreach($file in $manifest.files){
        Assert-ManagedPath $file.path
        if($file.path -eq '.agents/managed.json'){throw 'A manifest cannot own itself.'}
        if($seen[$file.path] -or -not (Test-CheckoutHash $Root $file.path $file.sha256 $checkout)){throw "Manifest drift: $($file.path)"}
        $seen[$file.path]=$true
    }
    foreach($required in 'AGENTS.md','.agents/scripts/agents.ps1','.agents/.gitignore','.agents/schemas/managed.schema.json'){
        if(-not $seen[$required]){throw "Missing managed asset: $required"}
    }
    $null=Get-ProjectSettings $Root
    return $manifest
}
function Get-JournalInfo([string]$Target,[string]$Id){
    if($Id -notmatch '^deploy-[a-f0-9]{32}$'){throw 'Invalid deployment transaction.'}
    $pointer=Read-AgentJson (Get-RuntimePath $Target "ledger/deployments/$Id.json")
    $path=Get-RuntimePath $Target "runs/$($pointer.run_id)/backup/journal.json"
    $journal=Read-AgentJson $path
    $owner=Read-AgentJson (Get-RuntimePath $Target "ledger/artifacts/$($pointer.artifact_id).json")
    if($journal.id -ne $Id -or $owner.category -ne 'backup' -or $owner.run_id -ne $pointer.run_id -or
        $owner.path -ne ".agents/runtime/runs/$($pointer.run_id)/backup" -or -not $owner.retain_reasons.Count -or
        (Get-TextHash (ConvertTo-AgentCanonicalJson $journal.entries)) -ne $pointer.digest){throw 'Invalid or retired backup.'}
    if($owner.status -ne 'active' -and $journal.status -ne 'applying' -and
        -not(Test-RuntimeArtifactFootprint $owner (Get-RuntimeFootprint $Target $owner.path))){throw 'Damaged deployment backup.'}
    return @{path=$path;owner=$owner;journal=$journal}
}
function Add-PlanItem($Plan,[string]$Path,[string]$Hash,[string]$Source='',[hashtable]$Checkout){
    $before=Get-AgentHash (Resolve-SafePath $Plan.identity.root $Path)
    if($Checkout -and $before -ne 'missing' -and $before -cne $Hash -and
       (Get-CheckoutTextHash $Plan.identity.root $Path $Checkout) -ceq $Hash){
        $Hash=$before
    }
    $action=if($before -eq $Hash){'unchanged'}elseif($Hash -eq 'missing'){'delete'}elseif($before -eq 'missing'){'create'}else{'update'}
    $Plan.operations+=@([ordered]@{action=$action;path=$Path;source=$Source;before=$before;after=$Hash})
}
# Only a verified migration journal may identify a newly created task tree.
# Deployment backups and the original predecessor run are never candidates.
function Get-ImportedTaskRoots($Journal){
    if($Journal.operation -ne 'migrate'){return}
    $created=@{}
    foreach($item in $Journal.entries){
        if($item.before -eq 'missing'){$created[$item.path]=$true}
    }
    foreach($path in $created.Keys | Sort-Object){
        if($path -cnotmatch '^\.agents/runtime/runs/run-([0-9a-f]{32})/task/revision-1\.json$'){continue}
        $token=$Matches[1]
        if(-not $created[".agents/runtime/ledger/v6/runs/run-$token.json"] -or
           -not $created[".agents/runtime/ledger/v6/artifacts/artifact-$token.json"]){
            throw 'Incomplete task ownership in migration journal.'
        }
        ".agents/runtime/runs/run-$token"
    }
}
function Assert-ImportedTaskTree([string]$Root,[string]$RunPath,$Journal,[switch]$Empty){
    $dir=Resolve-SafePath $Root $RunPath
    if(-not (Test-Path -LiteralPath $dir)){return}
    $allowed=@{}
    if(-not $Empty){
        foreach($entry in $Journal.entries){
            if($entry.before -eq 'missing' -and $entry.path.StartsWith("$RunPath/task/",[StringComparison]::Ordinal) -and
               $entry.path -cmatch '/revision-[1-9][0-9]*\.json$'){$allowed[$entry.path]=$true}
        }
    }
    foreach($item in (Get-RuntimeFootprint $Root $RunPath -PathsOnly).items){
        if($item.kind -eq 'directory' -and $item.path -cin @($RunPath,"$RunPath/task")){continue}
        if($item.kind -eq 'file' -and $allowed[$item.path]){continue}
        throw "Unexpected content in imported task: $($item.path)"
    }
}
function Get-DeploymentPlan([string]$Provider,[string]$Target,[string]$Operation,[string]$Id){
    $identity=Get-AgentIdentity $Target
    if($identity.root -eq $Provider){throw 'Cannot deploy into the distribution.'}
    $manifest=Resolve-SafePath $Target '.agents/managed.json'
    $plan=[ordered]@{schema_version='agents-deployment-plan/v6';version=(Get-AgentVersion $Provider);identity=$identity;operation=$Operation;id=$Id;conflicts=@();operations=@();review=@()}
    $data=@{};$old=@{files=@()};$new=@();$pending=@{};$owned=@{};$expected=@{}
    $migration=$Operation -eq 'migrate'
    $approved=@{}
    foreach($asset in Get-DeploymentEntries $Provider){$approved[$asset.path]=$asset.source}
    if(-not (Test-AgentAccess $Target)){$plan.conflicts+='No write permission detected.'}
    $lockDir=Get-RuntimePath $Target 'state/locks'
    foreach($lock in Get-ChildItem -LiteralPath $lockDir -File -ErrorAction SilentlyContinue){
        if($lock.Name -ne 'deployment.lock' -or -not $script:HoldingDeployLock){$plan.conflicts+="Lock: $($lock.Name)"}
    }
    foreach($f in Get-ChildItem -LiteralPath (Get-RuntimePath $Target 'ledger/deployments') -File -ErrorAction SilentlyContinue){
        $pointer=Read-AgentJson (Resolve-SafePath $Target ([IO.Path]::GetRelativePath($Target,$f.FullName).Replace('\','/')))
        $journal=Get-RuntimePath $Target "runs/$($pointer.run_id)/backup/journal.json"
        if((Test-Path -LiteralPath $journal) -and (Read-AgentJson $journal).status -eq 'applying' -and
            ($Operation -ne 'rollback' -or $Id -ne $f.BaseName)){$plan.conflicts+="Interrupted transaction: $($f.BaseName)"}
    }
    if($Operation -eq 'rollback'){
        $info=Get-JournalInfo $Target $Id
        $j=$info.journal
        if($j.status -notin 'committed','applying'){throw 'Already rolled back.'}
        $plan.journal_sha256=Get-AgentHash $info.path
        $plan.remove_empty_task_runs=@(Get-ImportedTaskRoots $j)
        foreach($path in $plan.remove_empty_task_runs){
            Assert-ImportedTaskTree $Target $path $j
        }
        $seen=@{}
        foreach($item in $j.entries){
            if($seen[$item.path]){throw 'Duplicate rollback destination.'}
            $seen[$item.path]=$true
            if($item.path -cnotmatch '^\.agents/(runtime/(state/v6/(archive|tasks/[\w-]+)\.json|runs/run-[a-f0-9]{32}/task/revision-\d+\.json|ledger/v6/(runs/run|artifacts/artifact)-[a-f0-9]{32}\.json)|memory/entries/[\w-]+\.json|config\.json)$'){
                Assert-ManagedPath $item.path -Migration:($j.operation -eq 'migrate')
            }
            if($j.operation -ne 'migrate' -and $item.path -notin @('.agents/managed.json','.agents/config.json') -and -not $approved.ContainsKey($item.path)){throw 'Unknown rollback path.'}
            if($item.before -ne 'missing'){
                $bytes=[Convert]::FromBase64String($item.backup)
                if((Get-BytesHash $bytes) -ne $item.before){throw 'Damaged rollback bytes.'}
                $data[$item.path]=$bytes
            }
            $current=Get-AgentHash (Resolve-SafePath $Target $item.path)
            if($current -ne $item.after -and ($j.status -ne 'applying' -or $current -ne $item.before)){$plan.conflicts+="Rollback drift: $($item.path)"}
            if($item.path -eq '.agents/.gitignore' -and $item.before -eq 'missing'){
                # Keep the journal and other retained runtime state out of Git.
                $plan.review+='Runtime ignore rule will remain in place.'
                continue
            }
            Add-PlanItem $plan $item.path $item.before
        }
    }else{
        $checkout=@{paths=@($approved.Keys)+@('.agents/managed.json')}
        if(Test-Path -LiteralPath $manifest){
            if($migration){
                . "$Provider/migrations/v5/import.ps1"
                $old=Read-AgentJson $manifest "$Provider/migrations/v5/schemas/managed.schema.json"
                $checkout.paths+=@($old.files.path)
                Test-OldOwnership $Target $old $checkout
                $state=Get-PreviousState $Target
                $plan.previous=$state.digest;$plan.review=$state.summary.review;$pending=$state.pending
                foreach($path in $state.changes.Keys){
                    if(Test-Path -LiteralPath (Resolve-SafePath $Target $path)){$plan.conflicts+="Unowned state: $path";continue}
                    $data[$path]=Get-JsonBytes $state.changes[$path]
                }
            }else{
                $old=Read-AgentJson $manifest "$Provider/schemas/managed.schema.json"
                if([version]$old.version -gt [version]$plan.version){throw 'Downgrade requires rollback.'}
            }
        }elseif($Operation -ne 'install'){throw 'A managed project is required.'}
        foreach($f in $old.files){
            if(-not $migration -and $approved[$f.path] -cne $f.source){throw "Unrecognized managed entry: $($f.path)"}
            Assert-ManagedPath $f.path -Migration:$migration
            if($owned[$f.path] -or -not (Test-CheckoutHash $Target $f.path $f.sha256 $checkout)){$plan.conflicts+="Managed file modified: $($f.path)"}
            $owned[$f.path]=$true
        }
        if($Operation -ne 'uninstall'){
            $new=@(Get-DeploymentEntries $Provider)
            foreach($f in $new){
                $expected[$f.path]=$true
                if($f.path -eq '.agents/.gitignore' -and (Test-CheckoutHash $Target $f.path $f.sha256 $checkout)){$owned[$f.path]=$true}
                if(-not $owned[$f.path] -and (Test-Path -LiteralPath (Resolve-SafePath $Target $f.path))){$plan.conflicts+="Unowned existing file: $($f.path)"}
                Add-PlanItem $plan $f.path $f.sha256 $f.source $checkout
            }
            $settings=Resolve-SafePath $Target '.agents/config.json'
            if(-not(Test-Path -LiteralPath $settings)){
                $checks=@()
                if($migration -and (Test-Path -LiteralPath (Resolve-SafePath $Target 'agents.json'))){
                    $priorConfig=Read-AgentJson (Resolve-SafePath $Target 'agents.json')
                    if($priorConfig.Contains('consumer_checks')){$checks=$priorConfig.consumer_checks}
                }
                $data['.agents/config.json']=Get-JsonBytes @{schema_version='agents-config/v6';consumer_checks=$checks}
            }else{$null=Read-AgentJson $settings "$Provider/schemas/config.schema.json"}
            if($data.ContainsKey('.agents/config.json') -and -not (Test-Json -Json ([Text.Encoding]::UTF8.GetString($data['.agents/config.json'])) -SchemaFile "$Provider/schemas/config.schema.json")){throw 'Review old wrapper configuration.'}
            $data['.agents/managed.json']=Get-JsonBytes @{schema_version='agents-managed/v6';version=$plan.version;layout='dot-agents-layout';files=$new}
            foreach($key in $data.Keys | Sort-Object){if($key -ne '.agents/managed.json'){Add-PlanItem $plan $key (Get-BytesHash $data[$key])}}
        }
        foreach($f in $old.files){
            if(-not $expected[$f.path]){
                if($Operation -eq 'uninstall' -and $f.path -eq '.agents/.gitignore'){continue}
                Add-PlanItem $plan $f.path 'missing'
            }
        }
        $after=if($Operation -eq 'uninstall'){'missing'}else{Get-BytesHash $data['.agents/managed.json']}
        Add-PlanItem $plan '.agents/managed.json' $after -Checkout $checkout
    }
    if($pending.Count){
        foreach($task in $pending.Keys|Sort-Object){
            $map=Get-ImportedTaskFiles $Target $pending[$task]
            foreach($key in $map.Keys){
                if(Test-Path -LiteralPath (Resolve-SafePath $Target $key)){$plan.conflicts+="Occupied task destination: $key"}
                $data[$key]=$map[$key]
                Add-PlanItem $plan $key (Get-BytesHash $map[$key])
            }
        }
    }
    if($plan.conflicts.Count){$plan.review+='Preserve conflicting files. Review before/after hashes against the distribution, integrate local changes separately and preview again.'}
    $plan.plan_digest=Get-TextHash (ConvertTo-AgentCanonicalJson $plan)
    return @{plan=$plan;data=$data;pending=$pending}
}

function Invoke-Deployment([string]$Provider,[string]$Target,[string]$Operation,[string]$Id,[string]$ExpectedDigest,[switch]$Apply){
    $Target=[IO.Path]::TrimEndingDirectorySeparator([IO.Path]::GetFullPath($Target))
    $preview=(Get-DeploymentPlan $Provider $Target $Operation $Id).plan
    if(-not $Apply){return $preview}
    if($preview.conflicts.Count){throw ($preview.conflicts -join ', ')}
    if($ExpectedDigest -cne $preview.plan_digest){throw 'Missing or stale preview digest.'}
    $lock=Enter-RuntimeLock $Target deployment
    $script:HoldingDeployLock=$true
    $run=$null
    try {
        $fresh=Get-DeploymentPlan $Provider $Target $Operation $Id
        if($fresh.plan.plan_digest -cne $ExpectedDigest -or $fresh.plan.conflicts.Count){throw 'Deployment changed after preview.'}
        $ops=@($fresh.plan.operations|Where-Object action -ne unchanged)
        if(-not $ops.Count -and $Operation -ne 'rollback'){return @{status='unchanged';plan_digest=$ExpectedDigest}}
        if($Operation -eq 'rollback'){
            $info=Get-JournalInfo $Target $Id
            $journal=$info.journal;$journalPath=$info.path;$backup=$info.owner
            [array]::Reverse($ops)
        }else{
            $entries=@(foreach($op in $ops){
                $dest=Resolve-SafePath $Target $op.path
                $before=''
                if($op.before -ne 'missing'){
                    $bytes=[IO.File]::ReadAllBytes($dest)
                    if((Get-BytesHash $bytes) -ne $op.before){throw 'Changed before backup.'}
                    $before=[Convert]::ToBase64String($bytes)
                }
                @{path=$op.path;before=$op.before;after=$op.after;backup=$before;mode=$(if(-not $IsWindows -and $op.before -ne 'missing'){[int][IO.File]::GetUnixFileMode($dest)}else{0})}
            })
            $Id='deploy-'+[guid]::NewGuid().ToString('N')
            $run=New-AgentRun $Target "Deployment $Id" 'deploy'
            $backup=Register-AgentArtifact -Root $Target -RunId $run.id -Path "$($run.path)/backup" -Category backup -Purpose 'Rollback journal with original bytes' -RetainReasons @('rollback dependency')
            $journalPath=Resolve-SafePath $Target "$($backup.path)/journal.json"
            $journal=@{id=$Id;status='applying';operation=$Operation;entries=$entries;plan_digest=$ExpectedDigest}
            Write-AgentJson $journalPath $journal -NoClobber -Root $Target
            $pointer=@{run_id=$run.id;artifact_id=$backup.id;digest=(Get-TextHash (ConvertTo-AgentCanonicalJson $entries))}
            Write-AgentJson (Get-RuntimePath $Target "ledger/deployments/$Id.json") $pointer -NoClobber -Root $Target
            $null=Get-JournalInfo $Target $Id
        }
        $checkedNew=$false
        foreach($op in $ops){
            $dest=Resolve-SafePath $Target $op.path
            if((Get-AgentHash $dest) -ne $op.before){throw "Concurrent target change: $($op.path)"}
            if($op.action -eq 'delete'){
                if($Operation -eq 'migrate' -and -not $checkedNew){
                    $checkedNew=$true
                    foreach($entry in $fresh.plan.operations|Where-Object { $_.source -and $_.after -ne 'missing' }){
                        if((Get-AgentHash (Resolve-SafePath $Target $entry.path)) -ne $entry.after){throw 'New payload failed verification.'}
                    }
                }
                Remove-Item -LiteralPath $dest
            }else{
                if($op.source){
                    $src=$op.source
                    if((Test-Path -LiteralPath (Join-Path $Provider 'plugin.json')) -and $src.StartsWith('.agents/skills/')){$src=$src.Substring(8)}
                    $bytes=[IO.File]::ReadAllBytes((Resolve-SafePath $Provider $src))
                }else{$bytes=$fresh.data[$op.path]}
                if((Get-BytesHash $bytes) -ne $op.after){throw 'Source changed after review.'}
                Write-AgentJson -Path $dest -Root $Target -Bytes $bytes -NoClobber:($op.before -eq 'missing')
                if(-not $IsWindows){
                    if($Operation -eq 'rollback'){
                        $mode=($journal.entries|Where-Object path -eq $op.path).mode
                        [IO.File]::SetUnixFileMode($dest,[IO.UnixFileMode]$mode)
                    }elseif($op.path -eq '.agents/bin/agents'){[IO.File]::SetUnixFileMode($dest,[IO.UnixFileMode]493)}
                }
            }
            if((Get-AgentHash $dest) -ne $op.after){throw "Post-write mismatch: $($op.path)"}
        }
        if($Operation -eq 'rollback'){
            foreach($path in $fresh.plan.remove_empty_task_runs){
                Assert-ImportedTaskTree $Target $path $journal -Empty
                foreach($relative in "$path/task",$path){
                    $dir=Resolve-SafePath $Target $relative
                    if([IO.Directory]::Exists($dir)){[IO.Directory]::Delete($dir,$false)}
                }
            }
        }
        if($Operation -notin 'rollback','uninstall'){
            $null=Assert-Consumer $Target
            $null=[IO.Directory]::CreateDirectory((Resolve-SafePath $Target '.agents/memory/entries'))
        }
        $journal.status=if($Operation -eq 'rollback'){'rolled_back'}else{'committed'}
        Write-AgentJson $journalPath $journal -Root $Target
        if($run){$null=Complete-AgentRun $Target $run.id}
        else{
            $tree=Get-RuntimeFootprint $Target $backup.path
            $backup.sha256=$tree.digest;$backup.items=$tree.items
            Write-AgentJson (Get-RuntimePath $Target "ledger/artifacts/$($backup.id).json") $backup -Root $Target
        }
        Add-RuntimeEvent $Target $Id $journal.status @{operation=$Operation;plan_digest=$ExpectedDigest}
        return @{status=$journal.status;transaction_id=$Id;artifact_id=$backup.id;plan_digest=$ExpectedDigest;changed_paths=@($ops|ForEach-Object path)}
    }catch{
        if($run -and (Read-AgentJson (Get-RuntimePath $Target "ledger/runs/$($run.id).json")).status -eq 'active'){$null=Complete-AgentRun $Target $run.id interrupted}
        throw
    }finally{
        $script:HoldingDeployLock=$false
        Exit-RuntimeLock $lock
    }
}

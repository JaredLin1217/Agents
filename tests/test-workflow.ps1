#requires -Version 7.4
param([Parameter(Mandatory)][ValidateSet('core','maintenance','deployment','migration','hooks','marketplace','platform')][string]$Suite)
$provider=Split-Path -Parent $PSScriptRoot
. "$provider/scripts/package-plugin.ps1"
. "$provider/scripts/agent-checks.ps1"
. "$PSScriptRoot/test-maintenance.ps1"
function Confirm-Result($Condition,[string]$Message){
    if(-not $Condition){throw "Assertion failed: $Message"}
}
function Confirm-Rejected([scriptblock]$Action,[string]$Pattern){
    try{$null=& $Action}catch{if($_.Exception.Message -notmatch $Pattern){throw};return}
    throw "Expected rejection: $Pattern"
}
function New-Project([string]$Name){
    $dir=Join-Path $sandbox $Name
    $null=[IO.Directory]::CreateDirectory($dir)
    $null=Invoke-AgentGit $dir @('init','-q')
    return $dir
}
function Write-Fixture([string]$Directory,[string]$File,[string]$Text){
    $path=Resolve-SafePath $Directory $File
    $null=[IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($path))
    [IO.File]::WriteAllText($path,$Text)
}
function Invoke-Change([string]$Distribution,[string]$Directory,[string]$Operation,[string]$Transaction=''){
    $plan=Invoke-Deployment $Distribution $Directory $Operation $Transaction ''
    Confirm-Result (-not $plan.conflicts.Count) ($plan.conflicts -join ', ')
    return Invoke-Deployment $Distribution $Directory $Operation $Transaction $plan.plan_digest -Apply
}
function Invoke-Tool([string]$Cli,[string[]]$Arguments,[int]$Expected=0){
    $out=@(& pwsh -NoProfile -File $Cli @Arguments)
    if($LASTEXITCODE -ne $Expected){throw "Unexpected exit $LASTEXITCODE for $Arguments $out"}
    return ConvertFrom-AgentJson ($out -join [char]10)
}
function Test-Core {
    $dir=New-Project '核心 project'
    $null=Invoke-Change $provider $dir install
    $cli=Join-Path $dir '.agents/scripts/agents.ps1'
    $null=Invoke-Tool $cli @('runtime','create','-ReadOnly','-Purpose','forbidden') 2
    $null=Invoke-Tool $cli @('deploy','unknown') 2
    $null=Invoke-Tool $cli @('memory','recall','-Bogus') 2
    $checks=@(Get-CheckIds Provider Changed @('README.md'))
    Confirm-Result ($checks -notcontains 'deployment' -and $checks -notcontains 'package') 'changed scope'
    $task=Read-AgentJson "$provider/docs/templates/task-input.json"
    $task.external_actions=@(@{id='once';action='Fixture handoff';status='completed';observed_utc=[DateTimeOffset]::UtcNow.ToString('o');evidence='fixture'})
    $null=Save-AgentTask $dir $task 0
    Confirm-Rejected {Save-AgentTask $dir $task 0} 'revision conflict'
    $pointer=Get-RuntimePath $dir 'state/tasks/example-task.json'
    $first=Read-AgentJson $pointer
    $task.latest_adjustment='Amended objective'
    $null=Save-AgentTask $dir $task 1
    $second=Read-AgentJson $pointer
    Write-AgentJson $pointer $first -Root $dir
    Confirm-Rejected {Save-AgentTask $dir $task 1} 'orphan'
    $repaired=Repair-AgentTaskPointer $dir $task.id $second.path 1 $second.sha256 'fixture interruption'
    Confirm-Result ($repaired.checkpoint.requirements.Count -eq 2) 'requirements lost'
    $task.external_actions[0].evidence='replaced'
    Confirm-Rejected {Save-AgentTask $dir $task 2} 'cannot be rewritten'
    $task.external_actions[0].evidence='fixture'
    $task.id='another'
    $null=Save-AgentTask $dir $task 0
    Confirm-Result (Resume-AgentTask $dir).selection_required 'ambiguous selection'
    $null=Invoke-AgentGit $dir @('add','AGENTS.md')
    Confirm-Result (Resume-AgentTask $dir $task.id).requires_reinspection 'index drift'
    $null=Save-AgentTask $dir $task 1 -Complete
    $v=Invoke-Tool $cli @('validate','changed','-Path','AGENTS.md')
    Confirm-Result ($v.passed -and (Test-Path -LiteralPath (Join-Path $dir $v.receipt_path))) 'consumer receipt'
    $task.id='example-task'
    $task.validation_receipts=@(@{path=$v.receipt_path;sha256=(Get-AgentHash (Join-Path $dir $v.receipt_path));result=$v.result;input_digest=$v.input_digest})
    $null=Save-AgentTask $dir $task 2 -Complete

    $fact=Read-AgentJson "$provider/docs/templates/knowledge-entry.json"
    $fact.sources[0].sha256=Get-AgentHash "$dir/AGENTS.md"
    $fact.verified_utc=[DateTimeOffset]::UtcNow.ToString('o')
    $fact.freshness.review_after_utc=[DateTimeOffset]::UtcNow.AddDays(1).ToString('o')
    $fact.id='one'
    Write-AgentJson "$dir/input.json" $fact -Root $dir
    Publish-ProjectKnowledge $dir 'input.json' -Automatic
    Confirm-Rejected {Publish-ProjectKnowledge $dir 'input.json'} 'immutable'
    Confirm-Result ((Get-ProjectKnowledge $dir -Tag contract -Query 'contract','other').entries.Count -eq 1) 'recall'
    Confirm-Result (-not (Get-ProjectKnowledge $dir -Now ([DateTimeOffset]::UtcNow.AddDays(2))).entries.Count) 'expired'
    $rules=[IO.File]::ReadAllBytes("$dir/AGENTS.md")
    Write-Fixture $dir AGENTS.md 'changed'
    Confirm-Result (-not (Get-ProjectKnowledge $dir).entries.Count) 'stale'
    [IO.File]::WriteAllBytes("$dir/AGENTS.md",$rules)
    $fact.id='two'
    Write-AgentJson "$dir/input.json" $fact -Root $dir
    Confirm-Rejected {Publish-ProjectKnowledge $dir 'input.json' -Automatic} 'conflict'
    Publish-ProjectKnowledge $dir 'input.json'
    Confirm-Result (-not (Get-ProjectKnowledge $dir).entries.Count) 'conflicting'
    $fact.id='three';$fact.supersedes=@('one','two')
    Write-AgentJson "$dir/input.json" $fact -Root $dir
    Publish-ProjectKnowledge $dir 'input.json'
    Confirm-Result ((Get-ProjectKnowledge $dir).entries[0].id -eq 'three') 'supersession'
    $fact.id='four';$fact.status='retracted';$fact.supersedes=@();$fact.retracts=@('three')
    Write-AgentJson "$dir/input.json" $fact -Root $dir
    Publish-ProjectKnowledge $dir 'input.json' retract
    Confirm-Result (-not (Get-ProjectKnowledge $dir).entries.Count) 'retraction must not revive prior entries'

    $clock=[DateTimeOffset]::UtcNow
    $test=New-AgentRun $dir 'expiry' -Now $clock
    $scratch=Register-AgentArtifact $dir $test.id "$($test.path)/scratch" scratch 'expiry'
    $bad=Register-AgentArtifact $dir $test.id "$($test.path)/changed" scratch 'drift'
    $receipt=Register-AgentArtifact $dir $test.id "$($test.path)/receipt" validation 'diagnostics'
    Write-Fixture $dir "$($bad.path)/input" 'original'
    $null=Complete-AgentRun $dir $test.id -Now $clock
    $time=$clock.AddDays(7)
    Confirm-Result (-not (Get-RuntimeCleanupPlan $dir $time.AddTicks(-1)).candidates.Count) 'early purge'
    Write-Fixture $dir "$($bad.path)/input" 'drift'
    $preview=Get-RuntimeCleanupPlan $dir $time
    Confirm-Result ($preview.candidates.Count -eq 1 -and $preview.candidates[0].id -eq $scratch.id) 'per-item drift'
    $lock=Enter-RuntimeLock $dir fixture
    try{Confirm-Rejected {Invoke-RuntimeCleanup $dir $preview $preview.digest $time} 'no longer safe'}finally{Exit-RuntimeLock $lock}
    $unknown=Get-RuntimePath $dir 'unknown'
    [IO.File]::WriteAllText($unknown,'unknown')
    Confirm-Result ((Get-RuntimeCleanupPlan $dir $time).blocked.Count -gt 0) 'unknown retained'
    [IO.File]::Delete($unknown)
    $link=Join-Path $dir 'test-link'
    $null=New-Item -ItemType $(if($IsWindows){'Junction'}else{'SymbolicLink'}) -Path $link -Target (Join-Path $dir '.agents/memory')
    try{Confirm-Rejected {Resolve-SafePath $dir 'test-link/entries'} 'Linked'}finally{[IO.Directory]::Delete($link,$false)}
    $null=Invoke-RuntimeCleanup $dir $preview $preview.digest $time
    Confirm-Result (-not (Test-Path -LiteralPath (Join-Path $dir $scratch.path))) 'cleanup'
    Confirm-Result ((Get-RuntimeCleanupPlan $dir $clock.AddDays(30) -Id $receipt.id).candidates.Count -eq 1) 'thirty days'
    $later=Get-RuntimeCleanupPlan $dir $clock.AddDays(91)
    Confirm-Result ($later.candidates.Count -eq 3) 'two completed tasks, diagnostics and protected dependencies'
    Confirm-Result ($later.candidates.id -notcontains $bad.id) 'changed instance'
    $interrupted=Read-AgentJson (Get-RuntimePath $dir "ledger/artifacts/$($receipt.id).json")
    Add-RuntimeEvent $dir $receipt.id 'delete-started' @{sha256=$interrupted.sha256}
    $recovered=& "$provider/scripts/runtime-artifacts.ps1" -Root $dir -Action Reconcile -Id $receipt.id -Reason 'interrupted' -Now $clock.AddDays(91) -ExpectedDigest (Get-AgentHash (Get-RuntimePath $dir "ledger/artifacts/$($receipt.id).json"))|ConvertFrom-Json
    Confirm-Result ($recovered.status -eq 'deleted') 'interrupted cleanup'
}
function Test-Deployment {
    $package=New-AgentPackage $provider
    $offline=Join-Path $sandbox 'offline 配布'
    $zip=Resolve-SafePath $provider "$($package.path)/$($package.artifacts[0].name)"
    [IO.Compression.ZipFile]::ExtractToDirectory($zip,$offline)
    $cli=Join-Path $offline 'scripts/agents.ps1'
    Confirm-Result ((Invoke-Tool $cli @('doctor')).role -eq 'Plugin') 'standalone distribution'
    $dir=New-Project 'nested/path with 空白'
    $argsPreview=@('deploy','install','-TargetPath',$dir,'-DryRun')
    $preview=Invoke-Tool $cli $argsPreview
    Confirm-Result (-not (Test-Path -LiteralPath "$dir/.agents")) 'dry run wrote files'
    Write-Fixture $dir 'AGENTS.md' 'local rules'
    $conflict=Invoke-Deployment $offline $dir install '' ''
    Confirm-Result ($conflict.conflicts.Count -gt 0) 'unowned conflict'
    Confirm-Rejected {Invoke-Deployment $offline $dir install '' $preview.plan_digest -Apply} 'unowned'
    Confirm-Result ([IO.File]::ReadAllText("$dir/AGENTS.md") -ceq 'local rules') 'overwrote existing rules'
    [IO.File]::Delete("$dir/AGENTS.md")
    Confirm-Rejected {Invoke-Deployment $offline $dir install '' wrong -Apply} 'stale'
    $change=Invoke-Tool $cli @('deploy','install','-TargetPath',$dir,'-Apply','-ExpectedDigest',$preview.plan_digest)
    Confirm-Result ($change.status -eq 'committed') 'offline installation'
    $local=Join-Path $dir '.agents/scripts/agents.ps1'
    Confirm-Result ((Invoke-Tool $local @('doctor')).status -eq 'ready') 'consumer doctor'
    Confirm-Result ((Invoke-Change $offline $dir install).status -eq 'unchanged') 'not idempotent'
    $ownedPath=Resolve-SafePath $dir '.agents/managed.json'
    $originalManifest=[IO.File]::ReadAllBytes($ownedPath)
    $owned=Read-AgentJson $ownedPath
    $owned.files=@($owned.files|Where-Object path -ne '.agents/scripts/project-hooks.ps1')
    Write-AgentJson $ownedPath $owned -Root $dir
    Confirm-Result ((Invoke-Tool $local @('doctor') 2).message -match 'Missing managed asset.*project-hooks') 'partial manifest marked healthy'
    $partial=Invoke-Deployment $offline $dir uninstall '' ''
    Confirm-Rejected {Invoke-Deployment $offline $dir uninstall '' $partial.plan_digest -Apply} 'Missing managed asset'
    $owned.version=[version]::new(6,0,1).ToString()
    $owned.files=@($owned.files | Where-Object path -notin @('.agents/docs/agents/deployment.json','.agents/schemas/deployment.schema.json'))
    Write-AgentJson $ownedPath $owned -Root $dir
    Confirm-Result ((Get-ManifestGaps $offline $owned) -ceq 'Missing managed asset: .agents/scripts/project-hooks.ps1') 'pre-catalog version bypassed ownership'
    [IO.File]::WriteAllBytes($ownedPath,$originalManifest)
    # Use a fresh checkout so Git cannot reuse the original worktree's stat cache.
    $null=Invoke-AgentGit $dir @('-c','core.autocrlf=false','add','--','AGENTS.md','.agents')
    $null=Invoke-AgentGit $dir @('-c','user.name=Fixture','-c','user.email=local@example.invalid',
        '-c',"core.hooksPath=$sandbox/no-hooks",'commit','--no-gpg-sign','-qm','Fixture')
    $clone=Join-Path $sandbox 'CRLF checkout'
    $null=Invoke-AgentGit $sandbox @('-c',"core.hooksPath=$sandbox/no-hooks",'clone','--quiet','--no-local',
        '-c','core.autocrlf=true','--',$dir,$clone)
    $rules=Resolve-SafePath $clone 'AGENTS.md'
    $crlf=[IO.File]::ReadAllText($rules)
    Confirm-Result ($crlf.Contains([string][char]13+[char]10)) 'missing Git newline conversion'
    $null=Assert-Consumer $clone
    Confirm-Result ((Invoke-Change $offline $clone upgrade).status -eq 'unchanged') 'checkout rewrite'
    Confirm-Result (-not (Test-Path -LiteralPath "$clone/.agents/memory")) 'clone should start without local memory'
    $checked=Invoke-Tool "$clone/.agents/scripts/agents.ps1" @('validate','checkpoint','-Scope','Consumer')
    Confirm-Result ($checked.clean -and $checked.result -eq 'passed' -and
        (Test-Path -LiteralPath (Resolve-SafePath $clone $checked.receipt_path))) 'clean checkout checkpoint'
    [IO.File]::AppendAllText($rules,'user addition')
    Confirm-Rejected {Assert-Consumer $clone} 'Manifest drift'
    Confirm-Result ((Invoke-Deployment $offline $clone upgrade '' '').conflicts.Count -gt 0) 'checkout drift'
    [IO.File]::WriteAllText($rules,$crlf)
    $manifest=Get-AgentHash "$dir/.agents/managed.json"
    $settings=Get-AgentHash "$dir/.agents/config.json"
    Write-Fixture $dir '.agents/memory/entries/owned.txt' 'retained'
    $spec=Read-AgentJson "$offline/agents.json"
    $current=[version]$spec.version
    $spec.version=[version]::new($current.Major,$current.Minor,$current.Build+1).ToString()
    Write-Fixture $offline agents.json ($spec|ConvertTo-Json -Depth 8)
    Write-Fixture $offline AGENTS.md ('upgrade'+[char]13+[char]10)
    $upgrade=Invoke-Change $offline $dir upgrade
    Confirm-Result ((Get-AgentVersion $dir) -eq $spec.version) 'version upgrade'
    $info=Get-JournalInfo $dir $upgrade.transaction_id
    $bytes=[IO.File]::ReadAllBytes($info.path)
    [IO.File]::AppendAllText($info.path,' ')
    Confirm-Rejected {Invoke-Deployment $offline $dir rollback $upgrade.transaction_id ''} 'Damaged'
    [IO.File]::WriteAllBytes($info.path,$bytes)
    $null=Invoke-Change $offline $dir rollback $upgrade.transaction_id
    Confirm-Result ((Get-AgentHash "$dir/.agents/managed.json") -eq $manifest) 'restore upgraded manifest'
    $uninstall=Invoke-Change $offline $dir uninstall
    Confirm-Result ((Get-AgentHash "$dir/.agents/config.json") -eq $settings -and (Test-Path -LiteralPath "$dir/.agents/memory/entries/owned.txt") -and -not (Test-Path -LiteralPath $local)) 'uninstall preservation'
    $null=Invoke-Change $offline $dir rollback $uninstall.transaction_id
    $null=Assert-Consumer $dir
    $broken=Get-JournalInfo $dir $change.transaction_id
    $broken.journal.status='applying'
    Write-AgentJson $broken.path $broken.journal -Root $dir
    Confirm-Rejected {Invoke-Deployment $offline $dir rollback $change.transaction_id ''} 'Damaged'
    # Simulate a hard stop before the deployment run was closed.
    $backupPath=Get-RuntimePath $dir "ledger/artifacts/$($broken.owner.id).json"
    $runPath=Get-RuntimePath $dir "ledger/runs/$($broken.owner.run_id).json"
    $broken.owner.status='active';$broken.owner.completed_utc=$null
    $broken.run.status='active';$broken.run.completed_utc=$null
    Write-AgentJson $backupPath $broken.owner -Root $dir
    Write-AgentJson $runPath $broken.run -Root $dir
    [IO.File]::Delete("$dir/AGENTS.md")
    Confirm-Result ((Invoke-Deployment $offline $dir upgrade '' '').conflicts.Count -gt 0) 'interrupted deployment'
    $null=Invoke-Change $offline $dir rollback $change.transaction_id
    Confirm-Result (-not (Test-Path -LiteralPath $local)) 'recover interrupted install'
    $recovered=Read-AgentJson $backupPath
    Confirm-Result ($recovered.status -eq 'completed' -and (Read-AgentJson $runPath).status -eq 'completed' -and
        $recovered.retain_reasons -contains 'rollback dependency' -and -not $recovered.expires_utc) 'interrupted backup not closed and protected'
}
function Test-Marketplace {
    $env:CODEX_HOME=Join-Path $sandbox 'codex'
    $null=[IO.Directory]::CreateDirectory($env:CODEX_HOME)
    $name='agents-governance@agents-local-marketplace'
    $null=codex plugin marketplace add $provider --json 2>> (Join-Path $sandbox 'codex-diagnostics.log')
    Confirm-Result ($LASTEXITCODE -eq 0) 'marketplace registration'
    $list=codex plugin list --available --marketplace agents-local-marketplace --json 2>> (Join-Path $sandbox 'codex-diagnostics.log')
    Confirm-Result ($LASTEXITCODE -eq 0 -and ($list -join '') -match 'agents-governance') 'marketplace discovery'
    $installed=codex plugin add $name --json 2>> (Join-Path $sandbox 'codex-diagnostics.log')|ConvertFrom-Json
    Confirm-Result ($LASTEXITCODE -eq 0 -and $installed.installedPath) 'installedPath'
    $cli=Join-Path $installed.installedPath 'scripts/agents.ps1'
    Confirm-Result ((Invoke-Tool $cli @('doctor')).status -eq 'ready') 'native plugin doctor'
    $target=New-Project 'native'
    $plan=Invoke-Tool $cli @('deploy','install','-TargetPath',$target,'-DryRun')
    $change=Invoke-Tool $cli @('deploy','install','-TargetPath',$target,'-Apply','-ExpectedDigest',$plan.plan_digest)
    Confirm-Result ($change.status -eq 'committed') 'native plugin deployment'
    $null=Assert-Consumer $target
    $null=codex plugin remove $name --json 2>> (Join-Path $sandbox 'codex-diagnostics.log')
    Confirm-Result ($LASTEXITCODE -eq 0 -and -not (Test-Path -LiteralPath $cli)) 'remove isolated plugin'
}
function Test-Hooks {
    $root=New-Project 'Hook 測試'
    $null=Invoke-Change $provider $root install
    $scriptFile=Join-Path $root '.agents/scripts/project-hooks.ps1'
    Confirm-Result (-not (Test-Path -LiteralPath "$root/.codex/hooks.json")) 'trust must be opt-in'
    $event=@{hook_event_name='SessionStart';cwd=(Join-Path $root '.agents/scripts');session_id='test';turn_id='turn';permission_mode='plan'}
    foreach($source in 'startup','resume','clear','compact','fork'){
        $event.source=$source
        $response=& $scriptFile -InputJson ($event|ConvertTo-Json)|ConvertFrom-Json
        Confirm-Result ($response.hookSpecificOutput.hookEventName -eq 'SessionStart') 'session event'
    }
    foreach($eventName in 'PreCompact','PostCompact'){
        foreach($trigger in 'manual','auto'){
            $event.trigger=$trigger;$event.hook_event_name=$eventName
            $response=& $scriptFile -InputJson ($event|ConvertTo-Json)|ConvertFrom-Json
            Confirm-Result ($response.systemMessage -and $response.systemMessage -notmatch 'could not') 'compact check'
        }
    }
    $event.hook_event_name='Stop'
    $env:AGENTS_RUN_ID='run-'+('1'*32)
    $response=& $scriptFile -InputJson ($event|ConvertTo-Json)|ConvertFrom-Json -AsHashtable
    Confirm-Result (-not $response.Contains('decision') -and -not (Test-Path -LiteralPath (Get-RuntimePath $root 'state/hooks'))) 'plan mode'
    $event.permission_mode='default'
    $response=& $scriptFile -InputJson ($event|ConvertTo-Json)|ConvertFrom-Json -AsHashtable
    Confirm-Result ($response.decision -eq 'block') 'one reminder'
    $response=& $scriptFile -InputJson ($event|ConvertTo-Json)|ConvertFrom-Json -AsHashtable
    Confirm-Result (-not $response.Contains('decision')) 'one per turn'
    $event.stop_hook_active=$true;$event.turn_id='second'
    $response=& $scriptFile -InputJson ($event|ConvertTo-Json)|ConvertFrom-Json -AsHashtable
    Confirm-Result (-not $response.Contains('decision')) 're-entry'
    $invalid=& $scriptFile -InputJson '{}'|ConvertFrom-Json
    Confirm-Result ($invalid.systemMessage -match 'could not') 'hook errors visible'
    $event.hook_event_name='SessionStart';$event.cwd=$provider
    $timer=[Diagnostics.Stopwatch]::StartNew()
    $measured=& pwsh -NoProfile -File "$provider/scripts/project-hooks.ps1" -InputJson ($event|ConvertTo-Json -Compress) -ReadOnly|ConvertFrom-Json
    $elapsed=$timer.ElapsedMilliseconds
    $limit=(Read-AgentJson "$provider/docs/templates/codex-hooks.json").hooks.SessionStart[0].hooks[0].timeout
    Confirm-Result ($measured.hookSpecificOutput.additionalContext -and $elapsed -lt 1000*$limit) 'hook timeout'
    "SessionStart $elapsed ms"
}
function Test-Migration {
    $snapshot=Join-Path $sandbox 'predecessor.zip'
    $null=Invoke-AgentGit $provider @('archive','--format=zip',"-o",$snapshot,'36a83a5')
    $zip=[IO.Compression.ZipFile]::OpenRead($snapshot)
    try{
    foreach($layout in 'root','dot'){
        $dir=New-Project "$layout project"
        $catalog=Read-AgentJson "$provider/migrations/v5/catalog.json"
        $manifest=@{schema_version='agents-managed/v5';version='5.0.0';layout=$(if($layout -eq 'root'){'root-layout'}else{'dot-agents-layout'});files=@()}
        foreach($name in $catalog.Keys){
            $destination=$catalog[$name][$layout]
            $out=Resolve-SafePath $dir $destination
            $null=[IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($out))
            [IO.Compression.ZipFileExtensions]::ExtractToFile($zip.GetEntry($name),$out)
            $manifest.files+=@(@{source=$name;path=$destination;sha256=(Get-AgentHash (Join-Path $dir $destination))})
        }
        $destination=$catalog['scripts/agents.ps1'][$layout]
        $before=Get-AgentHash (Join-Path $dir $destination)
        Write-Fixture $dir 'scripts/unowned.ps1' 'retain'
        Write-Fixture $dir '.agents/managed.json' ($manifest|ConvertTo-Json -Depth 8)
        Write-Fixture $dir 'business.txt' 'retain'
        $fact=Read-AgentJson "$provider/docs/templates/knowledge-entry.json"
        $fact.schema_version='agents-knowledge/v5'
        $fact.sources[0].path='business.txt';$fact.sources[0].sha256=Get-AgentHash "$dir/business.txt"
        $old="docs/memory/entries/$($fact.id).json"
        Write-Fixture $dir $old ($fact|ConvertTo-Json -Depth 10)
        $hash=Get-AgentHash (Join-Path $dir $old)
        $rid='run-'+('1'*32);$aid='artifact-'+('2'*32)
        $base=".agents/runtime/runs/$rid/task"
        $state=Read-AgentJson "$provider/docs/templates/task-input.json"
        $stamp=[DateTimeOffset]::UtcNow.ToString('o')
        $state.schema_version='agents-task/v5';$state.revision=1;$state.status='active'
        $state.updated_utc=$stamp;$state.completed_utc=$null;$state.migrated_from=$null
        $state.requirements=@(@{revision=1;recorded_utc=$stamp;objective=$state.objective;adjustment=$state.latest_adjustment;acceptance_criteria=$state.acceptance_criteria})
        $state.external_actions=@(@{id='once';action='Do not repeat';status='completed';observed_utc=$stamp;evidence='fixture'})
        $state.files=@(@{path='AGENTS.md';sha256=(Get-AgentHash "$dir/AGENTS.md")})
        $state.git=Get-TaskGitState $dir
        Write-Fixture $dir "$base/revision-1.json" ($state|ConvertTo-Json -Depth 12)
        $pointer=@{schema_version='agents-task-pointer/v5';id=$state.id;revision=1;status='active';path="$base/revision-1.json";sha256=(Get-AgentHash "$dir/$base/revision-1.json");base_path=$base;run_id=$rid;artifact_id=$aid}
        $record=@{schema_version='agents-artifact/v5';id=$aid;run_id=$rid;task_id=$state.id;creator='test';purpose='prior';category='task';path=$base;created_utc=$stamp;completed_utc=$null;expires_utc=$null;status='active';sha256=(Get-TextHash 'old');items=@();dependencies=@();retain_reasons=@();deleted_utc=$null}
        $prior=@{schema_version='agents-run/v5';id=$rid;path=".agents/runtime/runs/$rid";status='active'}
        Write-Fixture $dir ".agents/runtime/ledger/runs/$rid.json" ($prior|ConvertTo-Json)
        Write-Fixture $dir ".agents/runtime/ledger/artifacts/$aid.json" ($record|ConvertTo-Json)
        $path=".agents/runtime/state/tasks/$($state.id).json"
        $pointer.status='completed'
        Write-Fixture $dir $path ($pointer|ConvertTo-Json)
        $bad=Invoke-Deployment $provider $dir migrate '' ''
        Confirm-Result (($bad.review -join ' ') -match 'mismatch') 'ledger disagreement'
        $pointer.status='active'
        Write-Fixture $dir $path ($pointer|ConvertTo-Json)
        $plan=Invoke-Deployment $provider $dir migrate '' ''
        Confirm-Result (-not (Test-Path -LiteralPath "$dir/.agents/runtime/state/v6")) 'migration dry-run writes'
        Write-Fixture $dir AGENTS.md 'changed'
        Confirm-Rejected {Invoke-Deployment $provider $dir migrate '' $plan.plan_digest -Apply} 'Modified previous'
        Write-Fixture $dir AGENTS.md (((Invoke-AgentGit $provider @('show','36a83a5:AGENTS.md')) -join [char]10)+[char]10)
        $result=Invoke-Deployment $provider $dir migrate '' $plan.plan_digest -Apply
        $null=Assert-Consumer $dir
        $snapshot=Resume-AgentTask $dir $state.id
        Confirm-Result ($snapshot.checkpoint.external_actions[0].evidence -eq 'fixture' -and $snapshot.requires_reinspection) 'active task carried forward'
        Confirm-Result ((Get-ProjectKnowledge $dir -Expand).entries[0].lineage.sha256 -eq $hash) 'verified original'
        Confirm-Result ((Get-AgentHash (Join-Path $dir $old)) -eq $hash) 'original retained'
        if($layout -eq 'root'){Confirm-Result (-not (Test-Path -LiteralPath "$dir/scripts/agents.ps1")) 'retired owned path'}
        Confirm-Result ([IO.File]::ReadAllText("$dir/scripts/unowned.ps1") -ceq 'retain') 'unmanaged files'
        $imported=Read-AgentJson (Get-RuntimePath $dir "state/tasks/$($state.id).json")
        $tree=".agents/runtime/runs/$($imported.run_id)"
        $extra="$tree/task/local.txt"
        Write-Fixture $dir $extra 'untracked data'
        Confirm-Rejected {Invoke-Deployment $provider $dir rollback $result.transaction_id ''} 'Unexpected content'
        Confirm-Result ([IO.File]::ReadAllText("$dir/$extra") -ceq 'untracked data') 'local data changed'
        [IO.File]::Delete((Resolve-SafePath $dir $extra))
        $null=Invoke-Change $provider $dir rollback $result.transaction_id
        Confirm-Result ((Get-AgentHash (Join-Path $dir $destination)) -eq $before) 'predecessor restored'
        Confirm-Result ((Read-AgentJson "$dir/.agents/managed.json").schema_version -eq 'agents-managed/v5') 'prior manifest restored'
        Confirm-Result (-not (Test-Path -LiteralPath "$dir/$tree")) 'abandoned imported task run'
        if($layout -eq 'root'){
            # Simulate the empty task directory left by an older rollback.
            $null=[IO.Directory]::CreateDirectory((Resolve-SafePath $dir "$tree/task"))
            $retry=Invoke-Deployment $provider $dir migrate '' ''
            Confirm-Result (($retry.review -join ' ') -match 'verified empty task') 'residue provenance'
            Write-Fixture $dir $extra 'preserve'
            Confirm-Rejected {Invoke-Deployment $provider $dir migrate '' $retry.plan_digest -Apply} 'Unexpected content'
            Confirm-Result ([IO.File]::ReadAllText("$dir/$extra") -ceq 'preserve') 'unsafe residue removal'
            [IO.File]::Delete((Resolve-SafePath $dir $extra))
        }
        $null=Invoke-Change $provider $dir migrate
        $null=Assert-Consumer $dir
        $resumed=Resume-AgentTask $dir $state.id
        Confirm-Result ($resumed.checkpoint.external_actions[0].evidence -eq 'fixture' -and -not $resumed.gaps.Count) 'remigration task recovery'
        $inventory=Get-RuntimeInventory $dir
        Confirm-Result (-not $inventory.issues.Count -and -not $inventory.unknown.Count) 'remigration inventory'
        Confirm-Result ((Invoke-Change $provider $dir upgrade).status -eq 'unchanged') 'repeated upgrade changed files'
    }
    }finally{$zip.Dispose()}
}
$run=New-AgentRun $provider "Disposable $Suite" 'workflow'
$ok=$false
try{
    $asset=Register-AgentArtifact $provider $run.id "$($run.path)/fixture" scratch "Disposable $Suite tests"
    $sandbox=Resolve-SafePath $provider $asset.path
    $env:TEMP=$sandbox;$env:TMP=$sandbox;$env:TMPDIR=$sandbox
    switch($Suite){
        core {Test-Core}
        maintenance {Test-Maintenance}
        deployment {Test-Deployment}
        migration {Test-Migration}
        hooks {Test-Hooks}
        marketplace {Test-Marketplace}
        platform {Test-Core;Test-Maintenance;Test-Deployment;Test-Hooks}
    }
    $ok=$true
    "Verified $Suite"
}finally{
    $null=Complete-AgentRun $provider $run.id $(if($ok){'completed'}else{'failed'})
}

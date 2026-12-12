#requires -Version 7.4
# Loaded by test-workflow.ps1. Every mutation is under its registered fixture.
function Invoke-RedirectedCheck([string]$Directory,[string]$Command,[string]$InputJson=''){
    $start=[Diagnostics.ProcessStartInfo]::new('pwsh')
    $start.WorkingDirectory=$Directory
    $start.CreateNoWindow=$true
    $start.UseShellExecute=$false
    $start.RedirectStandardOutput=$start.RedirectStandardInput=$start.RedirectStandardError=$true
    $start.StandardInputEncoding=$start.StandardOutputEncoding=[Text.UTF8Encoding]::new($false)
    # Simulate a non-UTF console only in this disposable child process.
    foreach($arg in '-NoProfile','-NonInteractive','-Command',('[Console]::OutputEncoding=[Text.Encoding]::ASCII; '+$Command)){
        $start.ArgumentList.Add($arg)
    }
    $child=[Diagnostics.Process]::Start($start)
    try{
        $out=$child.StandardOutput.ReadToEndAsync()
        $err=$child.StandardError.ReadToEndAsync()
        if($InputJson){$child.StandardInput.WriteLine($InputJson)}
        $child.StandardInput.Close()
        if(-not $child.WaitForExit(20000)){$child.Kill($true);throw 'Redirected check timed out.'}
        Confirm-Result ($child.ExitCode -eq 0 -and -not $err.GetAwaiter().GetResult()) 'redirected CLI or hook failed'
        return ConvertFrom-AgentJson $out.GetAwaiter().GetResult()
    }finally{$child.Dispose()}
}
function Test-RedirectedSession([string]$Directory){
    Write-Fixture $Directory 'src/項目.csv' 'sample'
    $null=Invoke-AgentGit $Directory @('add','--','src/項目.csv')
    $manifest=Invoke-RedirectedCheck $Directory '& ./.agents/scripts/agents.ps1 doctor -ReadOnly -Json'
    Confirm-Result ($manifest.status -eq 'ready' -and $manifest.root -ceq $Directory) 'redirected Git root changed'
    $task=Read-AgentJson "$provider/docs/templates/task-input.json"
    $task.id='encoding'
    $task.latest_adjustment='核對中文檔名與指令'
    $task.boundaries=@('src/項目.csv')
    Write-Fixture $Directory 'candidate.json' ($task|ConvertTo-Json -Depth 8)
    $saved=Invoke-RedirectedCheck $Directory '& ./.agents/scripts/agents.ps1 task save -InputPath candidate.json -ExpectedRevision 0 -Json'
    $resumed=Resume-AgentTask $Directory $task.id
    Confirm-Result ($saved.checkpoint.latest_adjustment -ceq $task.latest_adjustment -and -not $resumed.requires_reinspection) 'redirected index or JSON drift'
    $handler=(Read-AgentJson "$provider/docs/templates/codex-hooks.json").hooks.SessionStart[0].hooks[0]
    $command=if($IsWindows){$handler.commandWindows}else{$handler.command}
    $prefix='pwsh -NoProfile -Command '
    Confirm-Result ($command.StartsWith($prefix)) 'hook command contract'
    $body=$command.Substring($prefix.Length+1,$command.Length-$prefix.Length-2)
    $nested=Join-Path $Directory src
    $event=@{hook_event_name='SessionStart';source='compact';cwd=$nested;permission_mode='plan'}|ConvertTo-Json -Compress
    $reply=Invoke-RedirectedCheck $nested $body $event
    $context=ConvertFrom-AgentJson $reply.hookSpecificOutput.additionalContext
    Confirm-Result ($context.latest_requirements.latest_adjustment -ceq $task.latest_adjustment -and
        -not $context.latest_requirements.requires_reinspection) 'redirected hook lost context'
    $null=Save-AgentTask $Directory $task 1 -Complete
    'Redirected CLI and hook preserved Unicode Git paths, the task index and the latest correction'
}

function Test-ProductMaintenance([string]$Directory) {
    $local=Join-Path $Directory '.agents/scripts/agents.ps1'
    $script='checks/quality.ps1'
    $config='.agents/config.json'
    $data='src/中文 example.txt'
    Write-Fixture $Directory $data 'before'
    Write-Fixture $Directory $script @'
param([string]$Mode)
if(-not (Test-Path -LiteralPath './src/中文 example.txt')){exit 7}
if(-not $env:AGENTS_RUN_ID -or -not $env:TEMP.Contains($env:AGENTS_RUN_ID)){exit 8}
if($Mode -eq 'fail'){'SYNTHETIC_OUTPUT_MARKER';exit 9}
if($Mode -eq 'mutate'){[IO.File]::AppendAllText("$PSScriptRoot/../src/中文 example.txt",'changed')}
if($Mode -notin 'fast','mutate'){exit 10}
'@
    $settings=@{schema_version='agents-config/v6';consumer_checks=@(
        @{path=$script;arguments=@('fast');paths=@('src/*')},
        @{path=$script;arguments=@('fail');paths=@('tests/*')}
    )}
    Write-Fixture $Directory $config ($settings|ConvertTo-Json -Depth 6 -Compress)
    $null=Invoke-AgentGit $Directory @('-c','core.autocrlf=false','add','-A')
    $null=Invoke-AgentGit $Directory @('-c','user.name=Fixture','-c','user.email=local@example.invalid',
        '-c',"core.hooksPath=$sandbox/no-hooks",'commit','--no-gpg-sign','-qm','Registered project checks')
    $first="product:$script";$second=$first+':2'
    foreach($path in 'src\中文 example.txt','./src/中文 example.txt',$data){
        $plan=Get-WorkPlan $Directory Consumer @($path) '' ''
        Confirm-Result ($plan.checks -ccontains $first -and $plan.checks -cnotcontains $second) 'select the affected wrapper only'
    }
    foreach($path in $config,$script){
        $plan=Get-WorkPlan $Directory Consumer @($path) '' ''
        Confirm-Result ($plan.checks -ccontains $first -and $plan.checks -ccontains $second) 'recheck changed configuration or wrapper'
    }
    $docs=Get-WorkPlan $Directory Consumer @('notes.md') '' ''
    Confirm-Result (-not @($docs.checks|Where-Object {$_ -like 'product:*' -or $_ -eq 'runtime'}).Count) 'daily scope expanded'
    Write-Fixture $Directory $data 'edited'
    $daily=Invoke-Tool $local @('validate','changed')
    Confirm-Result ($daily.paths -ccontains $data -and $daily.checks.id -ccontains $first -and $daily.checks.id -cnotcontains $second) 'project root or changed selection'
    $all=Invoke-Tool $local @('validate','checkpoint') 1
    $failure=$all.checks|Where-Object id -CEQ $second
    $receipt=[IO.File]::ReadAllText((Resolve-SafePath $Directory $all.receipt_path))
    Confirm-Result ($failure.exit_code -eq 9 -and $failure.result -eq 'failed' -and $receipt -notmatch 'SYNTHETIC_OUTPUT_MARKER') 'preserve exit code without raw product output'
    $settings.consumer_checks=@(@{path=$script;arguments=@('mutate')})
    Write-Fixture $Directory $config ($settings|ConvertTo-Json -Depth 6 -Compress)
    $null=Invoke-AgentGit $Directory @('-c','core.autocrlf=false','add','-A')
    $null=Invoke-AgentGit $Directory @('-c','user.name=Fixture','-c','user.email=local@example.invalid',
        '-c',"core.hooksPath=$sandbox/no-hooks",'commit','--no-gpg-sign','-qm','Clean input')
    $drift=Invoke-Tool $local @('validate','checkpoint') 1
    Confirm-Result (-not $drift.clean -and $drift.checks.id -contains 'integrity' -and
        [IO.File]::ReadAllText((Resolve-SafePath $Directory $data)) -ceq 'editedchanged') 'input mutation reported clean'
    $settings.consumer_checks[0].arguments=@('fast')
    Write-Fixture $Directory $config ($settings|ConvertTo-Json -Depth 6 -Compress)
    $preview=Invoke-Deployment $provider $Directory upgrade '' ''
    Write-Fixture $Directory $config (($settings|ConvertTo-Json -Depth 6 -Compress)+' ')
    Confirm-Rejected { Invoke-Deployment $provider $Directory upgrade '' $preview.plan_digest -Apply } 'stale'
    [IO.File]::Delete((Resolve-SafePath $Directory $config))
    $missing=Invoke-Tool $local @('doctor') 2
    Confirm-Result ($missing.message -match 'config.json') 'missing config diagnosed'
    $lost=Invoke-Tool $local @('validate','checkpoint') 1
    Confirm-Result ($lost.result -eq 'failed' -and $lost.checks.id -contains 'integrity' -and
        (Test-Path -LiteralPath (Resolve-SafePath $Directory $lost.receipt_path))) 'settings lost without failed receipt'
    Confirm-Result ((Invoke-Deployment $provider $Directory upgrade '' '').conflicts.Count -gt 0) 'missing config silently recreated'
    $settings.consumer_checks[0].path='checks/missing.ps1'
    Write-Fixture $Directory $config ($settings|ConvertTo-Json -Depth 6 -Compress)
    Confirm-Rejected {Assert-Consumer $Directory} 'missing.*project check'
    Confirm-Result ((Invoke-Deployment $provider $Directory upgrade '' '').conflicts.Count -gt 0) 'missing wrapper not diagnosed at preview'
    $settings.consumer_checks[0].path=$script
    Write-Fixture $Directory $config ($settings|ConvertTo-Json -Depth 6 -Compress)
    $healthy=Invoke-Tool $local @('validate','checkpoint')
    Confirm-Result ($healthy.passed -and $healthy.checks.id -contains $first) 'restored wrapper was not exercised'
    $registry='.agents/docs/agents/sources.json'
    $sources=Read-AgentJson (Resolve-SafePath $Directory $registry)
    $sources.sources[0].checked='2020-01-01'
    $sources.sources[0].next_review_due=[datetime]::new(2020,1,1).AddDays($sources.sources[0].refresh_interval_days).ToString('yyyy-MM-dd',[Globalization.CultureInfo]::InvariantCulture)
    Write-Fixture $Directory $registry ($sources|ConvertTo-Json -Depth 8)
    $managed=Read-AgentJson "$Directory/.agents/managed.json"
    ($managed.files|Where-Object path -eq $registry).sha256=Get-AgentHash "$Directory/$registry"
    Write-Fixture $Directory '.agents/managed.json' ($managed|ConvertTo-Json -Depth 8)
    $pending=Invoke-Tool $local @('validate','changed','-Path',$registry) 3
    $saved=Read-AgentJson (Resolve-SafePath $Directory $pending.receipt_path)
    Confirm-Result ($pending.result -eq 'needs_review' -and -not $pending.passed -and -not $saved.passed -and
        ($saved.checks|Where-Object id -eq sources).exit_code -eq 3) 'pending review appeared to pass'
    $settings.consumer_checks[0].arguments=@('fail')
    Write-Fixture $Directory $config ($settings|ConvertTo-Json -Depth 6 -Compress)
    $mixed=Invoke-Tool $local @('validate','changed','-Path',"$registry,$config") 1
    Confirm-Result ($mixed.result -eq 'failed' -and -not $mixed.passed -and $mixed.checks.result -contains 'needs_review' -and
        ($mixed.checks|Where-Object id -eq $first).exit_code -eq 9) 'pending review masked check failure'
    'Project checks verified selection, project root, privacy, exit codes, input drift and loss of configuration'
}

function Test-CheckpointRecovery([string]$Directory){
    $task=Read-AgentJson "$provider/docs/templates/task-input.json"
    $task.id='invalid-input';$task.acceptance_criteria=@()
    Confirm-Rejected {Save-AgentTask $Directory $task 0} 'schema|invalid|JSON'
    Confirm-Result (-not @(Get-TaskCandidates $Directory).Count) 'invalid input left an orphan'
    $task.id='case-sensitive';$task.objective='Inspect Module-A'
    $task.acceptance_criteria=@('All checks pass')
    $task.external_actions=@(@{id='action1';status='completed';action='Recorded local example';observed_utc=[DateTimeOffset]::UtcNow.ToString('o');evidence='Report-A'})
    $null=Save-AgentTask $Directory $task 0
    $task.objective='Inspect Module-a'
    $cased=Save-AgentTask $Directory $task 1
    Confirm-Result ($cased.checkpoint.requirements.Count -eq 2) 'case-sensitive requirements lost'
    $task.latest_adjustment='最新需求 '+('中文'*3500)
    $saved=Save-AgentTask $Directory $task 2
    Confirm-Result ($saved.checkpoint.requirements.Count -eq 3) 'adjustment missing'
    $task.external_actions[0].evidence='report-a'
    Confirm-Rejected {Save-AgentTask $Directory $task 3} 'cannot be rewritten'
    $task.external_actions[0].evidence='Report-A'
    $event=@{cwd=$Directory;permission_mode='plan';hook_event_name='SessionStart';source='compact'}
    $start=& "$Directory/.agents/scripts/project-hooks.ps1" -InputJson ($event|ConvertTo-Json -Compress)|ConvertFrom-Json
    $text=$start.hookSpecificOutput.additionalContext
    Confirm-Result ($text.Contains('最新需求') -and [Text.Encoding]::UTF8.GetByteCount($text) -le 5000) 'lost or unbounded compact context'
    $pointer=Get-RuntimePath $Directory "state/tasks/$($task.id).json"
    $prior=Read-AgentJson $pointer
    $lock=Enter-RuntimeLock $Directory
    try{
        Confirm-Rejected { Save-AgentTask $Directory $task 3 -Complete } 'runtime.lock|already exists|in use'
    }finally{Exit-RuntimeLock $lock}
    $resumed=Resume-AgentTask $Directory $task.id
    Confirm-Result ($resumed.checkpoint.status -eq 'active' -and $resumed.checkpoint.revision -eq 3 -and -not $resumed.gaps.Count) 'lock stranded a completion'
    Confirm-Rejected { Complete-AgentRun $Directory $prior.run_id } 'task complete'
    Confirm-Rejected { Register-AgentArtifact $Directory $prior.run_id ".agents/runtime/runs/$($prior.run_id)/extra" scratch 'extra' } 'single task artifact'
    $assetPath=Get-RuntimePath $Directory "ledger/artifacts/$($prior.artifact_id).json"
    $runPath=Get-RuntimePath $Directory "ledger/runs/$($prior.run_id).json"
    $active=Read-AgentJson $assetPath
    $running=Read-AgentJson $runPath
    $null=Save-AgentTask $Directory $task 3 -Complete
    $final=Read-AgentJson $pointer
    # Replay both historical crash windows without rewriting the task revision.
    Write-AgentJson $assetPath $active -Root $Directory
    Write-AgentJson $runPath $running -Root $Directory
    Confirm-Result ((Get-RuntimeInventory $Directory).issues.Count -gt 0) 'inconsistent ledger should be visible'
    Confirm-Rejected {Resume-AgentTask $Directory $task.id} 'reconciliation'
    Confirm-Rejected {Repair-AgentTaskPointer $Directory $task.id $final.path 4 ('0'*64) 'fixture'} 'changed'
    foreach($window in 'pointer','artifact'){
        if($window -eq 'artifact'){Write-AgentJson $runPath $running -Root $Directory}
        $repair=Repair-AgentTaskPointer $Directory $task.id $final.path 4 $final.sha256 'controlled interrupted completion'
        Confirm-Result ($repair.checkpoint.status -eq 'completed' -and (Get-AgentHash (Resolve-SafePath $Directory $final.path)) -ceq $final.sha256 -and
            (Read-AgentJson $assetPath).status -eq 'completed' -and (Read-AgentJson $runPath).status -eq 'completed') 'reviewed closure not reconciled'
        Confirm-Rejected {Repair-AgentTaskPointer $Directory $task.id $final.path 4 $final.sha256 'repeat'} 'interrupted task run'
    }
    $completed=Read-AgentJson $assetPath
    $deadline=[DateTimeOffset]::Parse($completed.completed_utc).AddDays(90)
    Confirm-Result (-not (Get-RuntimeCleanupPlan $Directory $deadline.AddTicks(-1) -Id $completed.id).candidates.Count) 'task eligible early'
    $preview=Get-RuntimeCleanupPlan $Directory $deadline -Id $completed.id
    Confirm-Result ($preview.candidates.Count -eq 1 -and -not $preview.blocked.Count) 'task expiry boundary'
    $null=Invoke-RuntimeCleanup $Directory $preview $preview.digest $deadline
    Confirm-Result (-not [IO.File]::Exists($pointer) -and (Resume-AgentTask $Directory $task.id).requires_reinspection) 'retired task pointer'
    'Task recovery verified lock contention, interrupted completion, exact action history, compact context and 90-day retention'
}

function Test-DurableSources([string]$Directory){
    $stamp=[DateTimeOffset]::UtcNow
    $fact=Read-AgentJson "$provider/docs/templates/knowledge-entry.json"
    $fact.verified_utc=$stamp.ToString('o')
    $fact.id='first';$fact.sources[0].sha256=Get-AgentHash "$Directory/AGENTS.md"
    Write-Fixture $Directory 'promote.json' ($fact|ConvertTo-Json -Depth 8)
    Publish-ProjectKnowledge $Directory 'promote.json' -Automatic
    $second='reviewed.md'
    Write-Fixture $Directory $second 'another review'
    $fact.id='second';$fact.sources[0].path=$second
    $fact.sources[0].sha256=Get-AgentHash "$Directory/$second"
    Write-Fixture $Directory 'promote.json' ($fact|ConvertTo-Json -Depth 8)
    Publish-ProjectKnowledge $Directory 'promote.json'
    Write-Fixture $Directory $second 'changed later'
    $blocked=Get-ProjectKnowledge $Directory
    Confirm-Result (-not $blocked.entries.Count -and $blocked.gaps.Count) 'stale claim silently resolved a conflict'
    Confirm-Result ((Get-WorkPlan $Directory Consumer @($second) '' '').checks -contains 'knowledge') 'changed knowledge source skipped'
    Confirm-Result ((Get-WorkPlan $Directory Consumer @('unrelated.md') '' '').checks -notcontains 'knowledge') 'unrelated knowledge verification'
    $fact.id='resolved';$fact.supersedes=@('first','second')
    $fact.sources[0].sha256=Get-AgentHash "$Directory/$second"
    Write-Fixture $Directory 'promote.json' ($fact|ConvertTo-Json -Depth 8)
    Publish-ProjectKnowledge $Directory 'promote.json'
    Write-Fixture $Directory $second 'second change'
    $fact.id='updated';$fact.supersedes=@('resolved')
    $fact.sources[0].sha256=Get-AgentHash "$Directory/$second"
    Write-Fixture $Directory 'promote.json' ($fact|ConvertTo-Json -Depth 8)
    Publish-ProjectKnowledge $Directory 'promote.json' -Automatic
    $fresh=Get-ProjectKnowledge $Directory
    Confirm-Result ($fresh.entries.Count -eq 1 -and $fresh.entries[0].id -eq 'updated' -and -not $fresh.gaps.Count) 'explicit verified refresh failed'
    $fact.id='unrelated';$fact.key='another';$fact.supersedes=@('updated')
    Write-Fixture $Directory 'promote.json' ($fact|ConvertTo-Json -Depth 8)
    Confirm-Rejected {Publish-ProjectKnowledge $Directory 'promote.json'} 'same knowledge key'
    $record=@(Read-RuntimeArtifacts $Directory|Where-Object category -eq backup)[0]
    $relative="$($record.path)/journal.json"
    $fact.sources[0].sha256=Get-AgentHash "$Directory/$relative"
    foreach($path in $relative,"./$relative",$relative.Replace('/','\')){
        $fact.sources[0].path=$path
        Confirm-Result (-not (Test-KnowledgeSources $Directory $fact)) 'temporary source was treated as durable'
    }
    $snapshot=Get-RuntimePath $Directory 'state/memory-index.json'
    [IO.File]::WriteAllText($snapshot,'broken cache')
    Confirm-Result ((Get-ProjectKnowledge $Directory).entries[0].id -eq 'updated') 'cache incorrectly authoritative'
    $null=Update-KnowledgeIndex $Directory
    Confirm-Result ((Read-AgentJson $snapshot).entries[0].id -eq 'updated') 'index rebuild'
    $fact.supersedes=@();$fact.sources[0].path=$second;$fact.sources[0].sha256=Get-AgentHash "$Directory/$second"
    foreach($i in 1..130){
        $fact.id="entry-$i";$fact.key="sample-$i"
        Write-Fixture $Directory ".agents/memory/entries/$($fact.id).json" ($fact|ConvertTo-Json -Depth 8 -Compress)
    }
    $view=Get-ProjectKnowledge $Directory -Summary -PriorityIds @('entry-99')
    Confirm-Result ($view.entries[0].id -ceq 'entry-99' -and $view.entries.Count -le 7 -and -not $view.gaps.Count) 'priority source missing from bounded summary'
    $fact.key='long-running'
    foreach($i in 1..256){
        $fact.id="history-$i"
        if($i -gt 1){$fact.supersedes=@("history-$($i-1)")}
        Write-Fixture $Directory ".agents/memory/entries/$($fact.id).json" ($fact|ConvertTo-Json -Depth 8 -Compress)
    }
    $chain=Get-ProjectKnowledge $Directory -Summary -PriorityIds @('history-1','history-256')
    Confirm-Result (-not $chain.gaps.Count -and $chain.entries[0].id -ceq 'history-256' -and
        'history-1' -notin $chain.entries.id) 'superseded ancestor returned after long history'
    $fact.id='history-1'
    foreach($parent in 'missing','history-256','HISTORY-2','entry-1'){
        $fact.supersedes=@($parent)
        Write-Fixture $Directory '.agents/memory/entries/history-1.json' ($fact|ConvertTo-Json -Depth 8 -Compress)
        $blocked=Get-ProjectKnowledge $Directory -Summary
        Confirm-Result ($blocked.gaps -contains 'Invalid supersession chain: history-256' -and -not $blocked.entries.Count) 'invalid ancestor accepted'
    }
    $fact.supersedes=@()
    Write-Fixture $Directory '.agents/memory/entries/history-1.json' ($fact|ConvertTo-Json -Depth 8 -Compress)
    Write-Fixture $Directory '.agents/memory/entries/bad.json' '{}'
    $invalid=Get-ProjectKnowledge $Directory -Summary
    Confirm-Result ($invalid.gaps -contains 'Invalid knowledge: bad.json' -and -not $invalid.entries.Count) 'bad batch member accepted'
    'Memory verified stale conflicts, replacement, key boundaries, runtime isolation and index recovery'
}

function Test-RunRecovery([string]$Directory){
    $clock=[DateTimeOffset]::UtcNow
    $run=New-AgentRun $Directory 'test registration' -Now $clock
    $artifact=Register-AgentArtifact $Directory $run.id "$($run.path)/payload" scratch 'diagnostic data'
    $other=Register-AgentArtifact $Directory $run.id "$($run.path)/protected" backup 'rollback data'
    $recordPath=Get-RuntimePath $Directory "ledger/artifacts/$($artifact.id).json"
    $record=Read-AgentJson $recordPath
    $item='known.txt'
    Write-Fixture $Directory "$($artifact.path)/$item" 'captured'
    $runRecord=Get-RuntimePath $Directory "ledger/runs/$($run.id).json"
    $lastMember=Get-RuntimePath $Directory "ledger/artifacts/$($other.id).json"
    $writeRecord=${function:Write-AgentJson}
    & {
        function Write-AgentJson([string]$Path,$Value,[string]$Root,[switch]$NoClobber){
            if($Path -ceq $lastMember){throw 'Controlled interruption'}
            & $writeRecord @PSBoundParameters
        }
        Confirm-Rejected {Complete-AgentRun $Directory $run.id -Now $clock} 'Controlled interruption'
    }
    $pending=Read-AgentJson $runRecord
    Confirm-Result ($pending.pending_close.status -ceq 'completed' -and (Read-AgentJson $recordPath).status -eq 'completed' -and
        (Read-AgentJson $lastMember).status -ceq 'active') 'partial closure fixture'
    Confirm-Result ((Get-RuntimeCleanupPlan $Directory $clock.AddDays(8)).blocked.Count -gt 0) 'partial run allowed cleanup'
    Confirm-Rejected {Complete-AgentRun $Directory $run.id failed} 'original status'
    Confirm-Rejected {Retire-AgentArtifact $Directory $artifact.id 'premature'} 'Close the run'
    Confirm-Rejected {Register-AgentArtifact $Directory $run.id "$($run.path)/unexpected" scratch 'extra'} 'pending close'
    Write-Fixture $Directory "$($artifact.path)/$item" 'changed'
    Confirm-Rejected {Complete-AgentRun $Directory $run.id} 'Payload changed'
    Write-Fixture $Directory "$($artifact.path)/$item" 'captured'
    $null=Complete-AgentRun $Directory $run.id -Now $clock.AddHours(1)
    $closed=Read-AgentJson (Get-RuntimePath $Directory "ledger/runs/$($run.id).json")
    Confirm-Result ($closed.artifact_ids.Count -eq 2 -and -not $closed.Contains('pending_close') -and
        $closed.completed_utc -ceq $pending.pending_close.completed_utc) 'run membership or original deadline missing'
    $clock=$clock.AddDays(7)
    $plan=Get-RuntimeCleanupPlan $Directory $clock -Id $artifact.id
    Confirm-Result ($plan.candidates.Count -eq 1 -and -not $plan.blocked.Count) 'reviewed scratch missing'
    $extra="$($artifact.path)/additional"
    Write-Fixture $Directory $extra 'must survive'
    Confirm-Rejected {Invoke-RuntimeCleanup $Directory $plan $plan.digest $clock} 'no longer safe'
    Confirm-Result ([IO.File]::ReadAllText("$Directory/$extra") -ceq 'must survive') 'unexpected content lost'
    [IO.File]::Delete((Resolve-SafePath $Directory $extra))
    $record=Read-AgentJson $recordPath
    $hash=Get-AgentHash $recordPath
    $payload=Resolve-SafePath $Directory $artifact.path
    [IO.File]::Delete((Resolve-SafePath $Directory "$($artifact.path)/$item"))
    [IO.Directory]::Delete($payload,$false)
    Confirm-Result ((Get-RuntimeInventory $Directory).issues.Count -gt 0) 'missing artifact was invisible'
    $argsForRepair=@{Root=$Directory;Action='Reconcile';Id=$artifact.id;ExpectedDigest=$hash;Reason='reviewed interrupted removal';Now=$clock}
    Confirm-Rejected {& "$provider/scripts/runtime-artifacts.ps1" @argsForRepair} 'eligible interrupted'
    Add-RuntimeEvent $Directory $artifact.id 'delete-started' @{sha256=$record.sha256;plan_digest=$plan.digest;path=$artifact.path}
    $repaired=& "$provider/scripts/runtime-artifacts.ps1" @argsForRepair|ConvertFrom-Json
    Confirm-Result ($repaired.status -eq 'deleted' -and -not (Get-RuntimeInventory $Directory).issues.Count) 'deletion recovery failed'
    Confirm-Result (-not (Get-RuntimeCleanupPlan $Directory $clock.AddDays(180) -Id $other.id).candidates.Count) 'backup was eligible without explicit retirement'
    $bad=Read-AgentJson $recordPath
    $bad.sha256='bad-hash'
    Write-AgentJson $recordPath $bad -Root $Directory
    Confirm-Rejected {Read-RuntimeArtifacts $Directory} 'schema|JSON|batch'
    'Runtime verified ownership, modified content, backup retention, missing payload, interrupted cleanup and invalid records'
}

function Test-InterruptedRollback {
    $dir=New-Project 'rollback recovery'
    $created=Invoke-Change $provider $dir install
    $id=$created.transaction_id
    $preview=Invoke-Deployment $provider $dir rollback $id ''
    $manifest=Resolve-SafePath $dir '.agents/managed.json'
    $original=[IO.File]::ReadAllBytes($manifest)
    [IO.File]::Delete($manifest)
    Confirm-Result ((Invoke-Deployment $provider $dir rollback $id '').conflicts.Count -gt 0) 'missing file without a rollback marker'
    [IO.File]::WriteAllBytes($manifest,$original)
    $info=Get-JournalInfo $dir $id
    $info.journal.status='rolled_back'
    $final=Get-JsonBytes $info.journal
    $info.pointer.rollback=@{original=(Get-AgentHash $info.path);final=(Get-BytesHash $final);digest=$preview.plan_digest}
    Write-AgentJson $info.pointer_path $info.pointer -Root $dir
    [IO.File]::Delete($manifest)
    Confirm-Result ((Invoke-Deployment $provider $dir install '' '').conflicts.Count -gt 0) 'unresolved rollback permitted another operation'
    Confirm-Rejected {Retire-AgentArtifact $dir $created.artifact_id 'premature'} 'Interrupted deployment'
    $rules=Resolve-SafePath $dir 'AGENTS.md'
    $bytes=[IO.File]::ReadAllBytes($rules)
    Write-Fixture $dir AGENTS.md 'user edit'
    Confirm-Result ((Invoke-Deployment $provider $dir rollback $id '').conflicts.Count -gt 0) 'unowned bytes accepted during resume'
    [IO.File]::WriteAllBytes($rules,$bytes)
    Confirm-Rejected { Invoke-Deployment $provider $dir rollback $id $preview.plan_digest -Apply } 'stale'
    $result=Invoke-Change $provider $dir rollback $id
    Confirm-Result ($result.status -eq 'rolled_back' -and -not [IO.File]::Exists($rules) -and
        -not (Get-JournalInfo $dir $id).resuming) 'rollback resume'
    Confirm-Rejected {Invoke-Deployment $provider $dir rollback $id ''} 'Already rolled back'
    'Rollback verified journal-bound continuation, user edits and replay prevention'
}

function Test-Maintenance {
    $console=New-Project 'redirected 中文'
    $null=Invoke-Change $provider $console install
    Test-RedirectedSession $console
    $project=New-Project 'product 中文'
    $null=Invoke-Change $provider $project install
    Test-ProductMaintenance $project
    $state=New-Project 'lifecycle'
    $null=Invoke-Change $provider $state install
    Test-CheckpointRecovery $state
    Test-DurableSources $state
    Test-RunRecovery $state
    Test-InterruptedRollback
}

function Assert-RequiredResults([string]$Root,$Checks){
    $ids=@(Get-CheckIds Provider Checkpoint @())
    if($Checks.Count -ne $ids.Count -or ($Checks.id -join '|') -cne ($ids -join '|')){throw 'Incomplete or duplicate check results.'}
    foreach($row in $Checks){
        if($row.result -ne 'passed' -or $row.exit_code -ne 0 -or $row.command -cne (Get-CheckCommand Checkpoint $row.id)){throw "Failed check: $($row.id)"}
    }
}
function Get-ReleaseSettings([string]$Root){
    $project=Read-AgentJson (Resolve-SafePath $Root 'agents.json') (Get-AgentAsset $Root 'schemas/project.schema.json')
    if($project.release_evidence -cne "docs/evidence/releases/v$($project.version)-runtime-evidence.json"){throw 'Release path does not match version.'}
    if(@(Invoke-AgentGit $Root @('status','--porcelain','--untracked-files=all')).Count){throw 'Clean committed sources required.'}
    if((Get-SourceReview $Root).status -ne 'passed'){throw 'Source deadlines require review.'}
    $knowledge=Get-ProjectKnowledge $Root
    if($knowledge.gaps.Count){throw 'Knowledge requires review.'}
    return $project
}
function Save-ReleaseEvidence([string]$Root,[string]$InputPath){
    $project=Get-ReleaseSettings $Root
    if($InputPath -notmatch '^\.agents/runtime/runs/run-[a-f0-9]{32}/validation/report\.json$'){throw 'Supply a registered checkpoint receipt.'}
    $source=Resolve-SafePath $Root $InputPath
    $r=Read-AgentJson $source (Get-AgentAsset $Root 'schemas/validation-report.schema.json')
    $owners=@(Read-RuntimeArtifacts $Root|Where-Object {$_.run_id -eq $r.run_id -and $_.category -eq 'validation' -and $_.status -eq 'completed' -and "$($_.path)/report.json" -ceq $InputPath})
    if($owners.Count -ne 1 -or -not(Test-RuntimeArtifactFootprint $owners[0] (Get-RuntimeFootprint $Root $owners[0].path))){throw 'Unverified receipt ownership.'}
    $plan=Get-WorkPlan $Root Provider @() '' '' Checkpoint
    $now=[DateTimeOffset]::UtcNow
    $start=[DateTimeOffset]::Parse($r.started_utc);$end=[DateTimeOffset]::Parse($r.finished_utc)
    if($r.scope -ne 'Provider' -or $r.profile -ne 'Checkpoint' -or $r.result -ne 'passed' -or -not $r.passed -or
        -not $r.clean -or $r.receipt_path -cne $InputPath -or $r.input_digest -ne $plan.source_digest -or
        $r.source_commit -ne $plan.identity.head -or $r.contract -ne (Get-CommandContract $Root) -or
        (ConvertTo-AgentCanonicalJson $r.host) -ne (ConvertTo-AgentCanonicalJson (Get-HostContract)) -or
        $start -gt $end -or $end -gt $now -or $end.AddDays(30) -le $now){throw 'Receipt cannot be reused for this release.'}
    Assert-RequiredResults $Root $r.checks
    $hashes=($r.checks|Where-Object id -eq 'package').details
    $evidence=[ordered]@{
        schema_version='agents-runtime-evidence/v6';workflow_version=$project.version;source_commit=$r.source_commit
        validated_content_digest=$r.input_digest;excluded_paths=@($project.release_evidence);contract=$r.contract
        run_started_utc=$r.started_utc;run_finished_utc=$r.finished_utc;duration_ms=[long]($end-$start).TotalMilliseconds
        working_tree_status_at_capture='clean';host=$r.host;commands=$r.checks;result='passed';scope='Provider and disposable targets'
        claims=@('Local checks only. See the platform matrix for CI results. No external pilot or model quality claim.')
        token_usage=@{status='unavailable';reason='No model benchmark'}
        review_after_utc=$end.AddDays(30).ToString('o');receipt_sha256=(Get-AgentHash $source)
        packages=@{plugin=$hashes[0];hooks=$hashes[1]}
    }
    $text=$evidence|ConvertTo-Json -Depth 60
    if($text -match '(?i)([A-Z]:\\\\|/Users/|/home/|sk-proj-)'){throw 'Private paths in release evidence.'}
    $schema=Get-AgentAsset $Root 'schemas/release-evidence.schema.json'
    if(-not(Test-Json -Json $text -SchemaFile $schema)){throw 'Invalid release evidence.'}
    $null=Get-ReleaseSettings $Root
    $path=Resolve-SafePath $Root $project.release_evidence
    Write-AgentJson $path $evidence -Root $Root
    $saved=Read-AgentJson $path $schema
    if((ConvertTo-AgentCanonicalJson $saved) -ne (ConvertTo-AgentCanonicalJson $evidence) -or
        (Get-WorkPlan $Root Provider @() '' '' Checkpoint).source_digest -ne $r.input_digest){throw 'Evidence verification failed.'}
    return @{status='captured';evidence=$project.release_evidence;source=$r.source_commit;receipt_sha256=$saved.receipt_sha256}
}
function Test-ReleaseGate([string]$Root){
    $project=Get-ReleaseSettings $Root
    $path=$project.release_evidence
    $entry=Read-AgentJson (Resolve-SafePath $Root $path) (Get-AgentAsset $Root 'schemas/release-evidence.schema.json')
    $plan=Get-WorkPlan $Root Provider @() '' '' Checkpoint
    $start=[DateTimeOffset]::Parse($entry.run_started_utc);$end=[DateTimeOffset]::Parse($entry.run_finished_utc)
    $due=[DateTimeOffset]::Parse($entry.review_after_utc)
    if($entry.workflow_version -ne $project.version -or $entry.result -ne 'passed' -or $entry.contract -ne (Get-CommandContract $Root) -or
        $entry.excluded_paths.Count -ne 1 -or $entry.excluded_paths[0] -cne $path -or
        $entry.validated_content_digest -ne $plan.source_digest -or $start -gt $end -or $end -gt [DateTimeOffset]::UtcNow -or
        $due -ne $end.AddDays(30) -or $due -le [DateTimeOffset]::UtcNow){throw 'Mismatched or stale release evidence.'}
    $null=Invoke-AgentGit $Root @('merge-base','--is-ancestor',$entry.source_commit,'HEAD')
    $changes=@(Invoke-AgentGit $Root @('diff','--name-only',"$($entry.source_commit)..HEAD"))
    if($changes.Count -ne 1 -or $changes[0] -cne $path){throw 'Require the committed evidence-only change.'}
    Assert-RequiredResults $Root $entry.commands
    $hashes=($entry.commands|Where-Object id -eq 'package').details
    if($hashes[0] -ne $entry.packages.plugin -or $hashes[1] -ne $entry.packages.hooks){throw 'Package evidence mismatch.'}
    return @{schema_version='agents-release-gate/v6';release_ready=$true;version=$project.version;source_commit=$entry.source_commit;commit=$plan.identity.head;packages=$entry.packages;evidence=$path}
}

param([string]$Script='Invoke-OktaLeaverDeactivate-v1.0.ps1')
# Tests for the deactivation engine against a stateful fake Okta and AD (mock-deact.ps1). No real system is contacted.
$ErrorActionPreference='Stop'
$root=$PSScriptRoot;$exe=(Get-Process -Id $PID).Path
$work=Join-Path ([IO.Path]::GetTempPath()) ('old-'+[guid]::NewGuid().ToString('N'));New-Item -ItemType Directory -Path $work|Out-Null
$script:fail=0
function Check([string]$Name,[bool]$Ok,[string]$Detail=''){if($Ok){Write-Host "PASS $Name"}else{Write-Host "FAIL $Name $Detail";$script:fail++}}
function I([string]$s){$x=($s -replace '[^A-Za-z0-9]','');return '00u'+($x+('z'*17)).Substring(0,17)}
$tz=[TimeZoneInfo]::FindSystemTimeZoneById('Eastern Standard Time')
$bt=[TimeZoneInfo]::ConvertTimeFromUtc([DateTime]::UtcNow,$tz).Date
function D([int]$Days){return $bt.AddDays($Days).ToString('yyyy-MM-dd')}
$meId=I 'me'

# ---- fixture builder: users, AD, termination report, reconciliation run folder
function New-Fixture([string]$Name,$Defs,[string[]]$TokenOwners=@()){
 $dir=Join-Path $work $Name;New-Item -ItemType Directory -Path $dir|Out-Null
 $users=New-Object System.Collections.Generic.List[object];$ad=[ordered]@{};$inject=[ordered]@{};$man=New-Object System.Collections.Generic.List[object];$term=New-Object System.Collections.Generic.List[string]
 $term.Add('EmployeeId,TerminationDate,Name')
 foreach($d in $Defs){
  $id=$(if($d.key -eq 'me'){$meId}else{I $d.key})
  $st=$(if($d.Contains('status')){$d.status}else{'ACTIVE'})
  $login=$(if($d.Contains('login')){$d.login}else{"$($d.key)@example.com"})
  $last=$(if($d.Contains('last')){$d.last}else{[DateTime]::UtcNow.AddDays(-90).ToString('yyyy-MM-ddTHH:mm:ss.000Z')})
  $apps=@(@{id=('0oa'+($d.key+'u'+('x'*17)).Substring(0,17));label="Direct app $($d.key)";scope='USER'},@{id=('0oa'+('grp'+('y'*17)).Substring(0,17));label='Group app';scope='GROUP'})
  $u=[ordered]@{id=$id;status=$st;transitioningToStatus=$(if($d.Contains('trans')){$d.trans}else{$null});lastLogin=$last;profile=[ordered]@{login=$login;firstName='Pat';lastName=$d.key;employeeNumber=$(if($d.Contains('liveEmp')){$d.liveEmp}else{$d.emp})};_groups=@('00gA','00gB');_apps=$apps;_roles=$(if($d.Contains('roles')){@($d.roles)}else{@()});_reads=0}
  $users.Add($u)
  if($d.Contains('inject')){$inject[$id]=@($d.inject)}
  if(-not $d.Contains('noManifest')){$man.Add([pscustomobject][ordered]@{OktaUserId=$id;EmployeeId=$d.emp;OktaStatus=$(if($d.Contains('manStatus')){$d.manStatus}else{$st});ADState=$(if($d.Contains('manAd')){$d.manAd}else{'DISABLED'});TerminationDay=$(if($d.Contains('term')){$d.term}else{D -10});ClearancePath='HR_TERMINATED';WouldClear='YES';ExecutionEligible='NO'})}
  if(-not $d.Contains('noAdKey') -and -not $ad.Contains($d.emp)){
   if($d.Contains('adLive')){$ad[$d.emp]=$d.adLive}else{$ad[$d.emp]=@(@{sam=$d.key;enabled=$false})}
  }
  if(-not $d.Contains('noTerm') -and -not $d.Contains('noManifest')){$term.Add("$($d.emp),$(if($d.Contains('term')){$d.term}else{D -10}),x")}
 }
 $state=[ordered]@{script=$Script;orgId='00oGOOD';meId=$meId;clockSkewSeconds=0;tokens403=$false;tokens=@($TokenOwners|ForEach-Object{@{id='00T'+[guid]::NewGuid().ToString('N').Substring(0,17);userId=$_}});users=$users;ad=$ad;inject=$inject}
 ($state|ConvertTo-Json -Depth 12)|Set-Content -LiteralPath (Join-Path $dir 'state.json') -Encoding UTF8
 $rec=Join-Path $dir 'recon';New-Item -ItemType Directory -Path $rec|Out-Null
 (@{Version='1.7';CreatedUtc=[DateTime]::UtcNow.AddHours(-2).ToString('o');ExpectedOrgId='00oGOOD';OktaUrl='https://t.okta.com'}|ConvertTo-Json)|Set-Content -LiteralPath (Join-Path $rec 'run.json') -Encoding UTF8
 '{}'|Set-Content -LiteralPath (Join-Path $rec 'summary.json') -Encoding UTF8
 $man|Export-Csv -LiteralPath (Join-Path $rec 'clearance-manifest.csv') -NoTypeInformation -Encoding UTF8
 $term|Set-Content -LiteralPath (Join-Path $dir 'term.csv') -Encoding UTF8
 return $dir
}
function Run([string]$Dir,[string]$Action,[int]$Max=50,[string]$Confirm='',[string]$Switches='',$Extra=@{}){
 $a=[ordered]@{Action=$Action;OktaUrl='https://t.okta.com';ExpectedOrgId='00oGOOD';BusinessTimeZone='Eastern Standard Time';MaxAccounts=$Max;ReconcileRunFolder=(Join-Path $Dir 'recon');TerminationCsv=(Join-Path $Dir 'term.csv');TerminationDateFormat='yyyy-MM-dd';AdServers=@('corp.example')}
 foreach($k in $Extra.Keys){$a[$k]=$Extra[$k]}
 $af=Join-Path $Dir ('args-'+[guid]::NewGuid().ToString('N')+'.json');($a|ConvertTo-Json -Depth 4)|Set-Content -LiteralPath $af -Encoding UTF8
 $argv=@('-NoProfile','-ExecutionPolicy','Bypass','-File',(Join-Path $root 'mock-deact.ps1'),'-State',(Join-Path $Dir 'state.json'),'-Out',(Join-Path $Dir 'out'),'-ArgsFile',$af)
 if($Confirm){$argv+=@('-Confirm',$Confirm)};if($Switches){$argv+=@('-Switches',$Switches)}
 $o=& $exe @argv 2>&1|ForEach-Object{[string]$_};return ($o -join "`n")
}
function LastExec([string]$Dir){return @(Get-ChildItem -LiteralPath (Join-Path $Dir 'out') -Directory -Filter 'exec-*'|Sort-Object Name)[-1].FullName}
function Plan([string]$Dir){$p=@(Import-Csv (Join-Path (LastExec $Dir) 'plan.csv'));$m=@{};foreach($r in $p){$m[$r.OktaUserId]=$r};return $m}
function Res([string]$Dir){$p=@(Import-Csv (Join-Path (LastExec $Dir) 'results.csv'));$m=@{};foreach($r in $p){$m[$r.OktaUserId]=$r};return $m}
function Calls([string]$Out,[string]$Key){$m=[regex]::Match($Out,'(?:^|\s)'+[regex]::Escape($Key)+'=(\d+)');if($m.Success){return [int]$m.Groups[1].Value};return 0}
function MockStatus([string]$Dir,[string]$Id){$s=Get-Content -LiteralPath (Join-Path $Dir 'state.json') -Raw|ConvertFrom-Json;foreach($u in $s.users){if($u.id -ceq $Id){return [string]$u.status}};return ''}
function Set-Mock([string]$Dir,[scriptblock]$Edit){$p=Join-Path $Dir 'state.json';$s=Get-Content -LiteralPath $p -Raw|ConvertFrom-Json;& $Edit $s;($s|ConvertTo-Json -Depth 12)|Set-Content -LiteralPath $p -Encoding UTF8}
function Ledger([string]$Dir){return @(Import-Csv (Join-Path (Join-Path $Dir 'out') 'deactivation-ledger.csv'))}

Write-Host "PowerShell $($PSVersionTable.PSVersion) $($PSVersionTable.PSEdition)"
# ---- 0. static checks
$path=Join-Path $root $Script
$tok=$null;$errs=$null;[void][Management.Automation.Language.Parser]::ParseFile($path,[ref]$tok,[ref]$errs)
Check 'engine parses' (@($errs).Count -eq 0) ((@($errs)|ForEach-Object{$_.Message}) -join '; ')
$src=Get-Content -LiteralPath $path -Raw
Check 'exactly one POST call site and one DELETE call site' (([regex]::Matches($src,'-Method POST')).Count -eq 1 -and ([regex]::Matches($src,'-Method DELETE')).Count -eq 1)
Check 'no PUT or PATCH' (-not ($src -match '(?i)-Method\s+(PUT|PATCH)'))
Check 'deactivate never sends email' ($src -match [regex]::Escape("lifecycle/deactivate`$' -and `$q -ceq '?sendEmail=false'"))
Check 'DELETE limited to sessions' ($src -match [regex]::Escape("/sessions`$' -and `$q -ceq '?oauthTokens=true'"))

# ---- main fixture
$pastOld=D -60
$defs=@(
 @{key='d1';emp='E1';roles=@('SUPER_ADMIN')},
 @{key='d2';emp='E2';status='PASSWORD_EXPIRED'},
 @{key='d3';emp='E3';adLive=@(@{sam='d3';enabled=$true})},
 @{key='d4';emp='E4';noTerm=$true},
 @{key='d5';emp='E5';term=(D 0)},
 @{key='d6';emp='E6'},@{key='d6x';emp='E6';noManifest=$true},
 @{key='d7';emp='E7';liveEmp='E7X'},
 @{key='d8';emp='E8'},
 @{key='d9';emp='E9';login='svc-payroll@example.com'},
 @{key='d10';emp='E10';term=$pastOld;last=[DateTime]::UtcNow.AddDays(-5).ToString('yyyy-MM-ddTHH:mm:ss.000Z')},
 @{key='d11';emp='E11';adLive='FAIL'},
 @{key='d12';emp='E12';adLive=@(@{sam='d12';enabled=$false},@{sam='d12b';enabled=$false})},
 @{key='d13';emp='E13'},
 @{key='me';emp='E14'},
 @{key='d15';emp='E15';trans='DEPROVISIONED'},
 @{key='d16';emp='E16';inject=@('timeout-applied')},
 @{key='d17';emp='E17';inject=@('post500')},
 @{key='d18';emp='E18';inject=@('post429')},
 @{key='d19';emp='E19';manStatus='PASSWORD_EXPIRED'},
 @{key='d20';emp='E20';status='DEPROVISIONED'},
 @{key='d22';emp='E22';manAd='NO_AD_ACCOUNT_FOUND';noAdKey=$true},
 @{key='d23';emp='E23';inject=@('empno-after-plan')},
 @{key='d24';emp='E24';adLive=@(1..7|ForEach-Object{@{sam="t$_";enabled=$false}})}
)
$F=New-Fixture 'main' $defs @((I 'd8'))
$excl=Join-Path $F 'exclude.csv';"EmployeeId`r`nE13"|Set-Content -LiteralPath $excl -Encoding UTF8

# ---- 1. plan only
$r=Run $F 'Suspend' 50 '' '' @{ExclusionCsv=$excl}
Check 'plan-only run finishes' ($r -match 'FINISHED' -and $r -match 'PLAN ONLY: nothing was changed') $r
Check 'plan-only makes no changes' ((Calls $r 'POST /api/v1/users/{id}/lifecycle/suspend') -eq 0 -and (Calls $r 'DELETE /api/v1/users/{id}/sessions') -eq 0) $r
$p=Plan $F
$exp=[ordered]@{d1='PROCEED|';d2='SKIP|CANNOT_SUSPEND_STATUS_PASSWORD_EXPIRED';d3='HOLD|AD_ACCOUNT_ENABLED_OR_UNREADABLE';d4='HOLD|NOT_IN_CURRENT_TERMINATION_REPORT';d5='HOLD|TERMINATION_NOT_YET_PASSED';
 d6='HOLD|NEW_OR_UNLISTED_OKTA_ACCOUNT_FOR_EMPLOYEE_ID';d7='HOLD|OKTA_EMPLOYEE_NUMBER_CHANGED';d8='HOLD|OWNS_ACTIVE_API_TOKEN';d9='HOLD|POSSIBLE_SERVICE_OR_SHARED_ACCOUNT';d10='HOLD|POSSIBLE_REHIRE_RECENT_SIGN_IN';
 d11='HOLD|AD_LOOKUP_FAILED';d12='HOLD|AD_ACCOUNTS_CHANGED_SINCE_RECONCILIATION';d13='HOLD|EXCLUDED_BY_LIST';me='HOLD|TOKEN_OWNER_ACCOUNT';d15='HOLD|OKTA_STATUS_IN_TRANSITION';
 d16='PROCEED|';d17='PROCEED|';d18='PROCEED|';d19='HOLD|REACTIVATED_SINCE_RECONCILIATION';d20='SKIP|ALREADY_DEPROVISIONED';d22='PROCEED|';d23='PROCEED|';d24='HOLD|EMPLOYEE_ID_PLACEHOLDER_SUSPECTED'}
foreach($k in $exp.Keys){
 $id=$(if($k -eq 'me'){$meId}else{I $k});$x=$p[$id];$want=$exp[$k] -split '\|',2
 $why=$(if($null -eq $x){'missing'}else{"$($x.Decision) hold=[$($x.HoldReasons)] skip=[$($x.SkipReasons)] notes=[$($x.Notes)]"})
 $ok=($null -ne $x -and $x.Decision -eq $want[0] -and ((-not $want[1]) -or (@(([string]$x.HoldReasons+';'+[string]$x.SkipReasons) -split ';') -contains $want[1])))
 Check "plan: $k -> $($exp[$k])" $ok $why
}
Check 'plan: admin role recorded as a note, not a hold' ($p[(I 'd1')].Notes -match 'ADMIN_ROLE:SUPER_ADMIN') $p[(I 'd1')].Notes
Check 'plan: no AD account allowed with note' ($p[(I 'd22')].Notes -match 'NO_AD_ACCOUNT') $p[(I 'd22')].Notes
$agg=Get-Content -LiteralPath (Join-Path (LastExec $F) 'aggregate-summary.txt') -Raw
Check 'aggregate summary has no identifiers' (-not ($agg -match '00u|E\d+\b|example\.com')) $agg

# ---- 2. wrong confirmation changes nothing
$r=Run $F 'Suspend' 50 'SUSPEND 99' 'Execute' @{ExclusionCsv=$excl}
Check 'wrong confirmation: nothing changed' ($r -match 'Confirmation did not match' -and (Calls $r 'POST /api/v1/users/{id}/lifecycle/suspend') -eq 0) $r

# ---- 3. execute suspend
$r=Run $F 'Suspend' 50 'SUSPEND 6' 'Execute' @{ExclusionCsv=$excl}
Check 'suspend run finishes' ($r -match 'FINISHED') $r
$x=Res $F
$want=[ordered]@{d1='VERIFIED';d16='VERIFIED_AFTER_AMBIGUOUS';d17='VERIFIED';d18='VERIFIED';d22='VERIFIED';d23='HELD_AT_FINAL_CHECK'}
foreach($k in $want.Keys){$o=$x[(I $k)];Check "suspend: $k -> $($want[$k])" ($null -ne $o -and $o.Outcome -eq $want[$k]) $(if($o){"$($o.Outcome) $($o.Detail)"}else{'missing'})}
Check 'suspend: POST count 7 (timeout not resent, 500 and 429 retried once each)' ((Calls $r 'POST /api/v1/users/{id}/lifecycle/suspend') -eq 7) $r
Check 'suspend: sessions ended for each suspended account' ((Calls $r 'DELETE /api/v1/users/{id}/sessions') -eq 5) $r
Check 'suspend: mock shows accounts suspended' ((MockStatus $F (I 'd1')) -eq 'SUSPENDED' -and (MockStatus $F (I 'd23')) -eq 'ACTIVE' -and (MockStatus $F (I 'd3')) -eq 'ACTIVE') ''
$L=Ledger $F
$intents=@($L|Where-Object{$_.Event -eq 'INTENT'})
Check 'ledger: an INTENT before every change, each with an outcome' ($intents.Count -eq 5 -and @($intents|Where-Object{$i=$_.ActionId;@($L|Where-Object{$_.ActionId -eq $i -and $_.Event -ne 'INTENT' -and $_.Event -ne 'SESSIONS'}).Count -eq 1}).Count -eq 5) ($L|Format-Table|Out-String)
$ex=LastExec $F;$snaps=@(Get-ChildItem (Join-Path $ex 'snapshots') -Filter '*.json')
$shaOk=$true;foreach($s in $snaps){$h=(Get-FileHash $s.FullName -Algorithm SHA256).Hash;if(@($L|Where-Object{$_.SnapshotSha256 -eq $h}).Count -lt 2){$shaOk=$false}}
Check 'snapshots saved and their hashes are in the ledger' ($snaps.Count -eq 5 -and $shaOk) "$($snaps.Count)"
$rp=@(Import-Csv (Join-Path $ex 'restore-plan.csv'))
Check 'restore plan written for each change' ($rp.Count -eq 5 -and $rp[0].HowToReverse -match 'Unsuspend') ''

# ---- 4. re-run never repeats a change
$r=Run $F 'Suspend' 50 'SUSPEND 0' 'Execute' @{ExclusionCsv=$excl}
$p=Plan $F
Check 're-run: already suspended accounts are skipped, no POST' ((Calls $r 'POST /api/v1/users/{id}/lifecycle/suspend') -eq 0 -and $p[(I 'd1')].SkipReasons -eq 'ALREADY_SUSPENDED') $r

# ---- 5. someone else un-suspends: we never fight it
Set-Mock $F {param($s) foreach($u in $s.users){if($u.id -ceq (I 'd22')){$u.status='ACTIVE'}}}
$r=Run $F 'Suspend' 50 '' '' @{ExclusionCsv=$excl}
$p=Plan $F
Check 'reversal by someone else is held' ($p[(I 'd22')].HoldReasons -match 'UNSUSPENDED_BY_SOMEONE_ELSE') $p[(I 'd22')].HoldReasons

# ---- 6. un-suspend our own suspension (pilot list limits it to one account)
$pl=Join-Path $F 'pilot1.csv';"OktaUserId`r`n$(I 'd1')"|Set-Content -LiteralPath $pl -Encoding UTF8
$r=Run $F 'Unsuspend' 50 'UNSUSPEND 1' 'Execute' @{PilotListCsv=$pl}
$x=Res $F
Check 'unsuspend: reverses our suspension' ($x[(I 'd1')].Outcome -eq 'VERIFIED' -and (MockStatus $F (I 'd1')) -eq 'ACTIVE') $r

# ---- 7. deactivate: soak, direct deactivation of non-suspendable statuses, race with someone else
$r=Run $F 'Deactivate' 50 '' '' @{ExclusionCsv=$excl}
$p=Plan $F
Check 'deactivate plan: ACTIVE account not suspended first is held' ($p[(I 'd1')].HoldReasons -match 'NOT_SUSPENDED_FIRST') $p[(I 'd1')].HoldReasons
Check 'deactivate plan: soak period enforced' ($p[(I 'd16')].HoldReasons -match 'SOAK_NOT_FINISHED') $p[(I 'd16')].HoldReasons
Check 'deactivate plan: PASSWORD_EXPIRED deactivates directly' ($p[(I 'd2')].Decision -eq 'PROCEED') "$($p[(I 'd2')].Decision) $($p[(I 'd2')].HoldReasons)"
Set-Mock $F {param($s) $s.inject|Add-Member -NotePropertyName (I 'd18') -NotePropertyValue @('deprov-race') -Force}
$pl=Join-Path $F 'pilot2.csv';"OktaUserId`r`n$(I 'd2')`r`n$(I 'd16')`r`n$(I 'd17')`r`n$(I 'd18')"|Set-Content -LiteralPath $pl -Encoding UTF8
$r=Run $F 'Deactivate' 50 'DEACTIVATE 4' 'Execute' @{PilotListCsv=$pl;SoakDays=0}
$x=Res $F
Check 'deactivate: three verified, one already done by someone else' ($x[(I 'd2')].Outcome -eq 'VERIFIED' -and $x[(I 'd16')].Outcome -eq 'VERIFIED' -and $x[(I 'd17')].Outcome -eq 'VERIFIED' -and $x[(I 'd18')].Outcome -eq 'ALREADY_DONE') (($x.Values|ForEach-Object{"$($_.OktaUserId) $($_.Outcome) $($_.Http)"}) -join '; ')
Check 'deactivate: no sessions call (Okta ends them itself)' ((Calls $r 'DELETE /api/v1/users/{id}/sessions') -eq 0) $r
$rp=@(Import-Csv (Join-Path (LastExec $F) 'restore-plan.csv'))
$d2=@($rp|Where-Object{$_.OktaUserId -eq (I 'd2')})
Check 'restore plan lists the direct app assignment that deactivation removed' ($d2.Count -eq 1 -and $d2[0].DirectAppAssignments -match 'Direct app d2' -and $d2[0].DirectAppAssignments -notmatch 'Group app') ($d2|Out-String)
$r=Run $F 'Deactivate' 50 '' '' @{ExclusionCsv=$excl}
$p=Plan $F
Check 'deactivate re-run: deprovisioned accounts skip' ($p[(I 'd2')].SkipReasons -eq 'ALREADY_DEPROVISIONED') $p[(I 'd2')].SkipReasons

# ---- 8. crash recovery: unfinished INTENT lines are resolved by reading the account
$lp=Join-Path (Join-Path $F 'out') 'deactivation-ledger.csv'
Add-Content -LiteralPath $lp -Value ('"2026-01-01T00:00:00Z","x","crash-1","'+(I 'd17')+'","E17","Deactivate","INTENT","","SUSPENDED","","","abc"')
Add-Content -LiteralPath $lp -Value ('"2026-01-01T00:00:00Z","x","crash-2","'+(I 'd3')+'","E3","Suspend","INTENT","","ACTIVE","","","abc"')
$r=Run $F 'Suspend' 50 '' '' @{ExclusionCsv=$excl}
$L=Ledger $F
Check 'crash recovery: change that happened is recorded as done' (@($L|Where-Object{$_.ActionId -eq 'crash-1' -and $_.Event -eq 'RESOLVED_DONE'}).Count -eq 1) $r
Check 'crash recovery: change that did not happen is recorded as not done' (@($L|Where-Object{$_.ActionId -eq 'crash-2' -and $_.Event -eq 'RESOLVED_NOT_DONE'}).Count -eq 1) $r

# ---- 9. guards that stop the whole run
$G=New-Fixture 'guards' @(@{key='g1';emp='G1'},@{key='g2';emp='G2';inject=@('post401')},@{key='g3';emp='G3'},@{key='g4';emp='G4'})
$r=Run $G 'Suspend' 50 'SUSPEND 4' 'Execute'
$x=Res $G
Check 'HTTP 401 on a change stops the run; the rest are not attempted' ($r -match 'STOPPED EARLY: HTTP_401_ON_CHANGE' -and $x[(I 'g1')].Outcome -eq 'VERIFIED' -and $x[(I 'g3')].Outcome -eq 'NOT_ATTEMPTED' -and $x[(I 'g4')].Outcome -eq 'NOT_ATTEMPTED') $r
$C=New-Fixture 'breaker' @(@{key='c1';emp='C1';inject=@('post400always')},@{key='c2';emp='C2';inject=@('post400always')},@{key='c3';emp='C3';inject=@('post400always')},@{key='c4';emp='C4'})
$r=Run $C 'Suspend' 50 'SUSPEND 4' 'Execute'
$x=Res $C
Check 'three failures in a row stop the run' ($r -match 'TOO_MANY_FAILURES' -and $x[(I 'c1')].Outcome -eq 'FAILED' -and $x[(I 'c4')].Outcome -eq 'NOT_ATTEMPTED') $r
$Mx=New-Fixture 'max' @(@{key='m1';emp='M1'},@{key='m2';emp='M2'},@{key='m3';emp='M3'})
$r=Run $Mx 'Suspend' 2 'SUSPEND 2' 'Execute'
Check 'MaxAccounts caps the changes' ((Calls $r 'POST /api/v1/users/{id}/lifecycle/suspend') -eq 2) $r
New-Item -ItemType File -Path (Join-Path (Join-Path $Mx 'out') 'STOP')|Out-Null
$r=Run $Mx 'Suspend' 50
Check 'STOP file refuses to start' ($r -match 'STOP: a STOP file exists') $r
Remove-Item -LiteralPath (Join-Path (Join-Path $Mx 'out') 'STOP')
Set-Mock $Mx {param($s) $s|Add-Member -NotePropertyName adDown -NotePropertyValue $true -Force}
$r=Run $Mx 'Suspend' 50
Check 'unreachable AD server refused before any Okta call' ($r -match "STOP: AD server 'corp.example' did not answer" -and (Calls $r 'GET /api/v1/users/me') -eq 0) $r
Set-Mock $Mx {param($s) $s.adDown=$false}
$pl=Join-Path $Mx 'pilot.csv';"OktaUserId`r`n$(I 'zz9')"|Set-Content -LiteralPath $pl -Encoding UTF8
$r=Run $Mx 'Suspend' 50 '' '' @{PilotListCsv=$pl}
Check 'pilot account not in the manifest is held' ((Plan $Mx)[(I 'zz9')].HoldReasons -eq 'NOT_IN_CLEARANCE_MANIFEST') $r

# ---- 10. refusals before anything is read or changed
$RF=New-Fixture 'refuse' @(@{key='r1';emp='R1'})
Set-Mock $RF {param($s) $s.clockSkewSeconds=900}
$r=Run $RF 'Suspend' 50
Check 'clock skew refused' ($r -match 'STOP: this PC clock differs from Okta') $r
Set-Mock $RF {param($s) $s.clockSkewSeconds=0;$s.tokens403=$true}
$r=Run $RF 'Suspend' 50
Check 'unreadable API tokens refused unless explicitly skipped' ($r -match "STOP: could not read the org's API tokens") $r
$r=Run $RF 'Suspend' 50 '' 'SkipApiTokenCheck'
Check 'API token check can be skipped explicitly' ($r -match 'FINISHED' -and $r -match 'API token owner check: SKIPPED') $r
$rj=Join-Path (Join-Path $RF 'recon') 'run.json';$orig=Get-Content -LiteralPath $rj -Raw
(@{Version='1.7';CreatedUtc=[DateTime]::UtcNow.AddDays(-10).ToString('o');ExpectedOrgId='00oGOOD';OktaUrl='https://t.okta.com'}|ConvertTo-Json)|Set-Content -LiteralPath $rj -Encoding UTF8
$r=Run $RF 'Suspend' 50 '' 'SkipApiTokenCheck'
Check 'old reconciliation refused' ($r -match 'STOP: the reconciliation run is .* days old') $r
(@{Version='1.6.1';CreatedUtc=[DateTime]::UtcNow.ToString('o');ExpectedOrgId='00oGOOD';OktaUrl='https://t.okta.com'}|ConvertTo-Json)|Set-Content -LiteralPath $rj -Encoding UTF8
$r=Run $RF 'Suspend' 50 '' 'SkipApiTokenCheck'
Check 'wrong reconciliation version refused' ($r -match 'needs a v1.7 run') $r
(@{Version='1.7';CreatedUtc=[DateTime]::UtcNow.ToString('o');ExpectedOrgId='00oOTHER';OktaUrl='https://t.okta.com'}|ConvertTo-Json)|Set-Content -LiteralPath $rj -Encoding UTF8
$r=Run $RF 'Suspend' 50 '' 'SkipApiTokenCheck'
Check 'reconciliation from another org refused' ($r -match 'belongs to a different Okta org') $r
Set-Content -LiteralPath $rj -Value $orig
Set-Mock $RF {param($s) $s.orgId='00oEVIL'}
$r=Run $RF 'Suspend' 50 '' 'SkipApiTokenCheck'
Check 'org pin mismatch refused' ($r -match 'STOP: org pin mismatch') $r
$r=Run $RF 'Suspend' 50 '' 'SkipApiTokenCheck' @{AdServers=@()}
Check 'missing AD servers refused' ($r -match 'AdServers is required') $r

# ---- 11. launcher: answers the questions, runs a plan only
$LF=New-Fixture 'launcher' @(@{key='l1';emp='L1'})
$cfgPath=Join-Path $LF 'leaver-config.psd1'
"@{OktaUrl='https://t.okta.com';ExpectedOrgId='00oGOOD';TerminationCsv='$(Join-Path $LF 'term.csv')';EmployeeIdColumn='EmployeeId';TerminationDateColumn='TerminationDate';TerminationDateFormat='yyyy-MM-dd';BusinessTimeZone='Eastern Standard Time';OutputRoot='$(Join-Path $LF 'recroot')'}"|Set-Content -LiteralPath $cfgPath -Encoding UTF8
$rr=Join-Path (Join-Path $LF 'recroot') 'run-20260101-000000';New-Item -ItemType Directory -Path $rr -Force|Out-Null;Copy-Item (Join-Path (Join-Path $LF 'recon') '*') $rr
Set-Mock $LF {param($s) $s.script='Run-LeaverDeactivate.ps1';$s|Add-Member -NotePropertyName answers -NotePropertyValue @('1','corp.example','5','','') -Force}
$af=Join-Path $LF 'largs.json';(@{ConfigPath=$cfgPath;ScriptPath=(Join-Path $root $Script)}|ConvertTo-Json)|Set-Content -LiteralPath $af -Encoding UTF8
$o=& $exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root 'mock-deact.ps1') -State (Join-Path $LF 'state.json') -Out (Join-Path $LF 'out') -ArgsFile $af 2>&1|ForEach-Object{[string]$_};$r=$o -join "`n"
Check 'launcher: questions answered, plan built, nothing changed' ($r -match 'FINISHED' -and $r -match 'PLAN ONLY: nothing was changed' -and $r -match 'Plan: 1 checked \| 1 ready' -and (Calls $r 'POST /api/v1/users/{id}/lifecycle/suspend') -eq 0) $r

if($env:KEEP_WORK){Write-Host "work: $work"}else{Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue}
Write-Host "---- $($script:fail) failure(s)"
if($script:fail -gt 0){exit 1}

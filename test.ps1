param([string]$Script='Invoke-OktaLeaverReconcile-v1.7.ps1')
$ErrorActionPreference='Stop'
$root=$PSScriptRoot;$exe=(Get-Process -Id $PID).Path
$work=Join-Path ([IO.Path]::GetTempPath()) ('olr-'+[guid]::NewGuid().ToString('N'));New-Item -ItemType Directory -Path $work|Out-Null
$script:fail=0
# termination dates relative to today in the business time zone (the script has no way to fake 'today')
$bt=[TimeZoneInfo]::ConvertTimeFromUtc([DateTime]::UtcNow,[TimeZoneInfo]::FindSystemTimeZoneById('Eastern Standard Time')).Date
$termPath=Join-Path $work 'term.csv'
Set-Content -LiteralPath $termPath -Value ((Get-Content -LiteralPath (Join-Path $root 'term.csv') -Raw).Replace('{TODAY}',$bt.ToString('yyyy-MM-dd')).Replace('{TOMORROW}',$bt.AddDays(1).ToString('yyyy-MM-dd')).Replace('{FUTURE}',$bt.AddDays(200).ToString('yyyy-MM-dd')).Replace('{YESTERDAY}',$bt.AddDays(-1).ToString('yyyy-MM-dd')))
function Check([string]$Name,[bool]$Ok,[string]$Detail=''){if($Ok){Write-Host "PASS $Name"}else{Write-Host "FAIL $Name $Detail";$script:fail++}}
function Run([string]$Out,[string]$Ad,[string[]]$Extra=@()){
 $argv=@('-NoProfile','-ExecutionPolicy','Bypass','-File',(Join-Path $root 'mock.ps1'),'-Script',$Script,'-Out',$Out,'-Term',$termPath,'-AdEv',$Ad)+$Extra
 $o=& $exe @argv 2>&1|ForEach-Object{[string]$_};return ($o -join "`n")
}
function RunDir([string]$Out){return @(Get-ChildItem -LiteralPath $Out -Directory|Sort-Object Name)[0].FullName}
Write-Host "PowerShell $($PSVersionTable.PSVersion) $($PSVersionTable.PSEdition) on $([Environment]::OSVersion.VersionString)"
$path=Join-Path $root $Script
$tok=$null;$errs=$null;[void][Management.Automation.Language.Parser]::ParseFile($path,[ref]$tok,[ref]$errs)
Check 'script parses' (@($errs).Count -eq 0) ((@($errs)|ForEach-Object{$_.Message}) -join '; ')
$src=Get-Content -LiteralPath $path -Raw
Check 'no write-capable HTTP methods in script' (-not ($src -match '(?i)-Method\s+(POST|PUT|DELETE|PATCH)'))
$ad=Join-Path $root 'ad.csv'

# 1. forced listing failure on page 3
$o1=Join-Path $work 'o1';$r=Run $o1 $ad @('-FailPage','3')
Check 'listing failure stops the run' ($r -match 'STOP: Okta listing failed \(HTTP_500\)') $r
$run=RunDir $o1;$ck=Get-Content (Join-Path $run 'okta-index-checkpoint.json') -Raw|ConvertFrom-Json
Check 'checkpoint saved after 2 pages' ([int]$ck.Pages -eq 2 -and $ck.Stage -eq 'LIST_NON_DEPROVISIONED') ($ck|ConvertTo-Json -Compress)

# 2. resume completes
$r=Run $o1 $ad @('-Resume',$run);$script:firstRun=$r
Check 'resume finishes' ($r -match 'FINISHED') $r
Check 'resume continues from saved page (2 listing calls)' ($r -match '/api/v1/users=2(\s|$)') $r
$idx=@(Import-Csv (Join-Path $run 'okta-index.csv'))
Check 'index has 499 rows, all unique' ($idx.Count -eq 499 -and @($idx|Select-Object -ExpandProperty Id -Unique).Count -eq 499) "rows=$($idx.Count)"
$expected=@(
 'R000001|HR_TERMINATED|YES||AD_DISABLED;ADMIN_ROLE','R000002|HR_TERMINATED|YES||AD_DISABLED;ADMIN_NOT_CHECKED','R000003|HOLD|NO|AD_ENABLED|','R000004|HOLD|NO|AD_MULTIPLE_AD_ACCOUNTS|',
 'R000005|HR_TERMINATED|YES||NO_AD_ACCOUNT','R000006|HR_TERMINATED|YES||AD_DISABLED;DUPLICATE_MULTIPLE_LIVE','R000007|NO_OKTA_ACCOUNT|NO|OKTA_NOT_FOUND|','R000008|ALREADY_ADDRESSED|NO||ALREADY_DEPROVISIONED',
 'R000009|HOLD|NO|READ_ERROR_HTTP_403|','R000010|HOLD|NO|OKTA_EMPLOYEE_NUMBER_CHANGED|','R000011|HR_TERMINATED|YES||AD_DISABLED;SOURCE_ID_REPEATED_CONFLICTING','R000012|HR_TERMINATED|YES||AD_DISABLED;SOURCE_ID_REPEATED_CONFLICTING',
 'R000013|HOLD|NO|AD_LOOKUP_INCOMPLETE|','R000014|HOLD|NO|AD_NOT_IN_AD_EXPORT|','R000015|HOLD|NO|OKTA_NOT_FOUND_LIVE|','R000016|HOLD|NO|SOURCE_ID_BLANK|',
 'R000017|HR_TERMINATED|YES||AD_DISABLED;SIGNED_IN_AFTER_TERMINATION','R000018|NO_OKTA_ACCOUNT|NO|OKTA_NOT_FOUND|','R000019|HOLD|NO|AD_EMPLOYEE_ID_DISAGREES|',
 'R000020|NO_OKTA_ACCOUNT|NO|OKTA_NOT_FOUND|','R000021|HOLD|NO|TERMINATION_DATE_INVALID|NO_TIMESTAMP',
 'R000022|EXCLUDED_FUTURE_TERMINATION|NO|TERMINATION_NOT_YET_PASSED|','R000023|EXCLUDED_FUTURE_TERMINATION|NO|TERMINATION_NOT_YET_PASSED|',
 'R000024|EXCLUDED_FUTURE_TERMINATION|NO|TERMINATION_NOT_YET_PASSED|','R000025|HOLD|NO|TERMINATION_DATE_MISSING|','R000026|HR_TERMINATED|YES||AD_DISABLED','R000027|HR_TERMINATED|YES||AD_DISABLED;SUSPENDED_REVIEW',
 'R000028|ALREADY_ADDRESSED|NO||ALL_MATCHES_DEPROVISIONED','R000029|HR_TERMINATED|YES||AD_DISABLED;DUPLICATE_ONE_LIVE','R000030|HR_TERMINATED|YES||AD_DISABLED;SOURCE_ID_REPEATED_IDENTICAL','R000031|HR_TERMINATED|YES||AD_DISABLED;SOURCE_ID_REPEATED_IDENTICAL',
 'R000032|HR_TERMINATED|YES||AD_DISABLED;CREATED_AFTER_TERMINATION;ACTIVATED_AFTER_TERMINATION','R000033|HR_TERMINATED|YES||AD_DISABLED;ACTIVATED_AFTER_TERMINATION',
 'R000034|HOLD|NO|POSSIBLE_REHIRE_RECENT_SIGN_IN|SIGNED_IN_AFTER_TERMINATION','R000035|HR_TERMINATED|YES||ALL_AD_ACCOUNTS_DISABLED','R000036|HOLD|NO|AD_ENABLED|',
 'R000037|HOLD|NO|AD_LOOKUP_INCOMPLETE|','R000038|HOLD|NO|SOURCE_DATES_DISAGREE|','R000039|EXCLUDED_FUTURE_TERMINATION|NO|TERMINATION_NOT_YET_PASSED|',
 'R000040|HOLD|NO|EMPLOYEE_ID_PLACEHOLDER_SUSPECTED|','R000041|HOLD|NO|AD_MULTIPLE_AD_ACCOUNTS|','R000042|HOLD|NO|AD_MULTIPLE_AD_ACCOUNTS|','R000043|HOLD|NO|AD_MULTIPLE_AD_ACCOUNTS|','R000044|HOLD|NO|EMPLOYEE_ID_PLACEHOLDER_SUSPECTED|')
$rows=@(Import-Csv (Join-Path $run 'all-rows.csv'))
$actual=@($rows|ForEach-Object{$_.SourceRowKey+'|'+$_.ClearancePath+'|'+$_.WouldClear+'|'+$_.HoldReasons+'|'+$_.Notes})
for($i=0;$i -lt $expected.Count;$i++){$a=$(if($i -lt $actual.Count){$actual[$i]}else{'<missing>'});Check "row $($expected[$i].Split('|')[0])" ($a -ceq $expected[$i]) "got $a"}
Check 'row count 44' ($rows.Count -eq 44)
$mf0=@(Import-Csv (Join-Path $run 'clearance-manifest.csv'))
Check 'manifest: one row per Okta account (14), both live E6 accounts, repeated E28 merged' ($mf0.Count -eq 14 -and @($mf0|Where-Object{$_.EmployeeId -eq 'E6'}).Count -eq 2 -and @($mf0|Where-Object{$_.EmployeeId -eq 'E28'})[0].SourceRowKeys -eq 'R000030;R000031' -and @($mf0|Select-Object -ExpandProperty OktaUserId -Unique).Count -eq 14) "rows=$($mf0.Count)"
Check 'manifest: one-live duplicate clears only the live account' (@($mf0|Where-Object{$_.EmployeeId -eq 'E27'}).Count -eq 1 -and @($mf0|Where-Object{$_.EmployeeId -eq 'E27'})[0].OktaUserId -match '^00ue27a') ''
$adt=@(Import-Csv (Join-Path $run 'ad-team-followup.csv'))
Check 'AD team list: enabled AD (E3, E33) and no AD account (E5); not the future leaver E22' ((@($adt|ForEach-Object{$_.EmployeeId+':'+$_.Reason}) -join ',') -eq 'E3:AD_STILL_ENABLED_FOR_HR_LEAVER,E5:NO_AD_ACCOUNT_FOR_HR_LEAVER,E33:AD_STILL_ENABLED_FOR_HR_LEAVER') (@($adt|ForEach-Object{$_.EmployeeId+':'+$_.Reason}) -join ',')
$r1=@($rows|Where-Object{$_.EmployeeId -eq 'E1'})[0];$r2=@($rows|Where-Object{$_.EmployeeId -eq 'E2'})[0];$r15=@($rows|Where-Object{$_.EmployeeId -eq 'E15'})[0]
Check 'admin roles read (role, failed read, none)' ($r1.AdminRoles -eq 'SUPER_ADMIN' -and $r2.AdminRoles -eq 'CHECK_FAILED_HTTP_403' -and $r15.AdminRoles -eq 'NONE') (($r1.AdminRoles,$r2.AdminRoles,$r15.AdminRoles) -join ',')
Check 'sign-in gap in days' ($r15.SignInDaysAfterTermination -eq '92') $r15.SignInDaysAfterTermination
$ag=Get-Content (Join-Path $run 'aggregate-summary.txt') -Raw
Check 'summary buckets sign-in gaps and admin roles' ($ag -match '31\+ days 1' -and $ag -match 'HAS_ADMIN_ROLE 1' -and $ag -match 'CHECK_FAILED_HTTP_403 1') $ag
Check 'summary breaks down users without employeeNumber' ($ag -match 'without employeeNumber, by source:\s+OKTA 2') $ag
$r8=@($rows|Where-Object{$_.EmployeeId -eq 'E8'})[0];Check 'deprovisioned single match is live-verified' ($r8.StatusSource -eq 'LIVE' -and $r8.OktaStatus -eq 'DEPROVISIONED') ($r8|Out-String)
$r29=@($rows|Where-Object{$_.EmployeeId -eq 'E27'})[0];Check 'one-live duplicate names the live account' ($r29.OktaLiveIds -match '^00ue27a' -and $r29.OktaProvider -match 'ACTIVE_DIRECTORY:corp.example') ($r29|Out-String)
$qf=@(Import-Csv (Join-Path (Join-Path $run 'exceptions') 'possible-rehire.csv'));Check 'exception files carry resolution columns' (@($qf[0].PSObject.Properties.Name) -contains 'Resolution' -and @($qf[0].PSObject.Properties.Name) -contains 'EvidenceRef')
Check 'aggregate reports final-state coverage' ((Get-Content (Join-Path $run 'aggregate-summary.txt') -Raw) -match 'Final state reached: \d+ of 44 rows')
Check 'today and future rows have no exception queue' (@($rows|Where-Object{$_.ClearancePath -eq 'EXCLUDED_FUTURE_TERMINATION' -and $_.Queues}).Count -eq 0)
$fx=@(Import-Csv (Join-Path $run 'excluded-future-termination.csv'))
Check 'excluded-future-termination.csv has 4 rows' ($fx.Count -eq 4) "rows=$($fx.Count)"
$lr=(Get-Content (Join-Path $run 'live-reads.csv') -Raw)
Check 'no live read of not-yet-terminated or bad-date users' (-not ($lr -match '00ue2[0123]|00ue19z|00ue35')) ''
Check 'AD-enabled future leaver not in ad-enabled queue' (-not ((Get-Content (Join-Path (Join-Path $run 'exceptions') 'ad-enabled.csv') -Raw) -match 'E22'))
$mf=@(Import-Csv (Join-Path $run 'clearance-manifest.csv'))
Check 'manifest carries the date check' (@($mf|Where-Object{$_.TerminationDateCheck -ne 'PASSED' -or -not $_.DateCheckedOn}).Count -eq 0)
Check 'ExecutionEligible NO on every row' (@($rows|Where-Object{$_.ExecutionEligible -ne 'NO'}).Count -eq 0)
$agg=Get-Content (Join-Path $run 'aggregate-summary.txt') -Raw
Check 'aggregate summary has no identifiers' (-not ($agg -match '00u|\bE\d+\b|guid-'))
if($env:OS -eq 'Windows_NT'){$acl=(& icacls.exe $run) -join "`n";Check 'run folder ACL not inherited' (-not ($acl -match '\(I\)')) $acl}

# self-check script
$chk=Join-Path $root 'Test-LeaverRun.ps1'
function SelfCheck([string]$Folder){$ErrorActionPreference='Continue';$o=& $exe -NoProfile -ExecutionPolicy Bypass -File $chk -RunFolder $Folder 2>&1|ForEach-Object{[string]$_};return ($o -join "`n")}
$r=SelfCheck $run
Check 'self-check passes on a good run' ($r -match 'ALL CHECKS PASSED' -and $r -notmatch 'FAIL ') $r
Check 'self-check output has no identifiers' (-not ($r -match '00u|\bE\d+\b|guid-')) $r
$bad=Join-Path $work 'badrun';Copy-Item -LiteralPath $run -Destination $bad -Recurse
$br=@(Import-Csv (Join-Path $bad 'all-rows.csv'));($br|Where-Object{$_.ClearancePath -eq 'EXCLUDED_FUTURE_TERMINATION'}|Select-Object -First 1).WouldClear='YES';$br[0].ExecutionEligible='YES'
$br|Export-Csv -LiteralPath (Join-Path $bad 'all-rows.csv') -NoTypeInformation -Encoding UTF8
$r=SelfCheck $bad
Check 'self-check catches tampered rows' ($r -match 'FAIL  no row is authorized for execution' -and $r -match 'FAIL  not-yet-terminated rows never clear' -and $r -match 'CHECK\(S\) FAILED') $r
$bad2=Join-Path $work 'badrun2';Copy-Item -LiteralPath $run -Destination $bad2 -Recurse
$bm=@(Import-Csv (Join-Path $bad2 'clearance-manifest.csv'));$bm[0].LastLoginDay=$bm[0].DateCheckedOn;$bm[0].TerminationDay='2020-01-01';$bm=@($bm)+@($bm[1]);$bm|Export-Csv -LiteralPath (Join-Path $bad2 'clearance-manifest.csv') -NoTypeInformation -Encoding UTF8
$br2=@(Import-Csv (Join-Path $bad2 'all-rows.csv'));($br2|Where-Object{$_.WouldClear -eq 'YES'}|Select-Object -First 1).ADState='ENABLED';$br2|Export-Csv -LiteralPath (Join-Path $bad2 'all-rows.csv') -NoTypeInformation -Encoding UTF8
$r=SelfCheck $bad2
Check 'self-check catches recent sign-in, repeated account and enabled AD' ($r -match 'FAIL  cleared: no account signed in during the last 30 days' -and $r -match 'FAIL  cleared: no Okta account appears twice' -and $r -match 'FAIL  cleared: AD disabled or no AD account') $r

# lock: a run folder in use by another process cannot be resumed
$lk=New-Object IO.FileStream((Join-Path $run 'run.lock'),[IO.FileMode]::OpenOrCreate,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None)
try{$r=Run $o1 $ad @('-Resume',$run)}finally{$lk.Dispose()}
Check 'locked run folder refuses a second run' ($r -match 'already using this run folder') $r
Remove-Item -LiteralPath (Join-Path $run 'run.lock') -Force -ErrorAction SilentlyContinue

# 3. second resume retries only the read error
$r=Run $o1 $ad @('-Resume',$run)
Check 'second resume: only 1 live read, no listing' ($r -match 'calls: /api/v1/users/\{id\}=1\s*$' -and $r -notmatch '/api/v1/users=') $r

# 3b. resume on a later business date re-reads every candidate; old reads kept as history
$lrPath=Join-Path $run 'live-reads.csv';$old=@(Import-Csv $lrPath)
$old|ForEach-Object{$_.ReadUtc=[DateTime]::UtcNow.AddDays(-2).ToString('o')};$old|Export-Csv -LiteralPath $lrPath -NoTypeInformation -Encoding UTF8
$r=Run $o1 $ad @('-Resume',$run)
Check 'next-day resume re-reads all 33 matched users (placeholder ID skipped)' ($r -match 'calls: /api/v1/users/\{id\}=33(\s|$)') $r
Check 'old reads kept as history' (@(Import-Csv $lrPath).Count -eq ($old.Count+33)) ''
$rows2=@(Import-Csv (Join-Path $run 'all-rows.csv'))
Check 'cleared rows use a live read from today' (@($rows2|Where-Object{$_.WouldClear -eq 'YES'}).Count -eq 15 -and @($rows2|Where-Object{$_.IdentityStatus -eq 'LIVE_READ_STALE'}).Count -eq 0) ''

# 3d. a run that crosses midnight: reads stamped after the start day still count (no re-reads, nothing stale)
$cur=@(Import-Csv $lrPath);$cur|ForEach-Object{$_.ReadUtc=[DateTime]::UtcNow.AddDays(1).ToString('o')};$cur|Export-Csv -LiteralPath $lrPath -NoTypeInformation -Encoding UTF8
$r=Run $o1 $ad @('-Resume',$run)
Check 'midnight crossover: only the one failing read is retried' ($r -match 'calls: /api/v1/users/\{id\}=1\s*$') $r
$rows3=@(Import-Csv (Join-Path $run 'all-rows.csv'))
Check 'midnight crossover: nothing stale, same 15 cleared' (@($rows3|Where-Object{$_.WouldClear -eq 'YES'}).Count -eq 15 -and @($rows3|Where-Object{$_.IdentityStatus -eq 'LIVE_READ_STALE'}).Count -eq 0) ''

# 3c. launcher preflight (offline)
$cfgOk=Join-Path $work 'cfg-ok.psd1'
Set-Content -LiteralPath $cfgOk -Value ("@{OktaUrl='https://t.okta.com';ExpectedOrgId='00oGOOD';TerminationCsv='"+$termPath+"';AdEvidenceCsv='"+$ad+"';EmployeeIdColumn='EmployeeId';TerminationDateColumn='TerminationDate';AdEmployeeIdColumn='EmployeeId';TerminationDateFormat='yyyy-MM-dd';BusinessTimeZone='Eastern Standard Time';AllowedStatuses='ACTIVE'}")
$launcher=Join-Path $root 'Run-LeaverReconcile.ps1'
function Launch{$ErrorActionPreference='Continue';$o=& $exe -NoProfile -ExecutionPolicy Bypass -File $launcher @args 2>&1|ForEach-Object{[string]$_};return ($o -join "`n")}
$r=(Launch -ConfigPath $cfgOk -ScriptPath $path -PreflightOnly)
Check 'launcher preflight passes and counts dates' ($r -match 'PREFLIGHT OK' -and $r -match 'passed 38 \| today or later \(excluded\) 4 \| missing 1 \| invalid 1' -and $r -match 'not a date') $r
$r=(Launch -ConfigPath (Join-Path $root 'leaver-config.psd1') -ScriptPath $path -PreflightOnly)
Check 'launcher refuses the unfilled template' ($r -match 'still CHANGE_ME') $r
$cfgBad=Join-Path $work 'cfg-bad.psd1';Set-Content -LiteralPath $cfgBad -Value ((Get-Content $cfgOk -Raw).Replace("TerminationDateColumn='TerminationDate'","TerminationDateColumn='TermDate'"))
$r=(Launch -ConfigPath $cfgBad -ScriptPath $path -PreflightOnly)
Check 'launcher names a wrong column and lists real ones' ($r -match "no 'TermDate' column" -and $r -match 'Columns found: EmployeeId, TerminationDate') $r
$src2=(Get-Content -LiteralPath $launcher -Raw)
Check 'launcher has no network calls' (-not ($src2 -match '(?i)Invoke-(RestMethod|WebRequest)'))

# 4-7 stops
$ad2=Join-Path $work 'ad2.csv';Copy-Item $ad $ad2;Add-Content -LiteralPath $ad2 -Value 'NEW,NEW,0,,,dc1,1,0,AD_STATUS_OBSERVED,x,2026,a,,'
$r=Run $o1 $ad2 @('-Resume',$run);Check 'resume refuses changed AD file' ($r -match 'hash mismatch') $r
$ad3=Join-Path $work 'ad3.csv';$l=@(Get-Content $ad);Set-Content -LiteralPath $ad3 -Value ($l+$l[-1])
$r=Run (Join-Path $work 'o3') $ad3;Check 'duplicate AD key stops' ($r -match 'same employee ID twice') $r
$r=Run (Join-Path $work 'o4') $ad @('-Org','00oBAD');Check 'org pin mismatch stops' ($r -match 'org pin mismatch') $r
$ad5=Join-Path $work 'ad5.csv';Set-Content -LiteralPath $ad5 -Value ((Get-Content $ad -Raw) -replace 'VerifiedBy','Verifier')
$r=Run (Join-Path $work 'o5') $ad5;Check 'missing column stops' ($r -match "no 'VerifiedBy' column") $r
$r=Run (Join-Path $work 'o9') $ad @('-St','ACTIVE,DISABLED');Check 'unknown status name stops' ($r -match "'DISABLED', which is not an Okta user status") $r
$r=Run (Join-Path $work 'o7') $ad @('-Tz','Not A Zone');Check 'unknown time zone stops' ($r -match 'not a known time zone') $r
$t8=Join-Path $work 'term8.csv';Set-Content -LiteralPath $t8 -Value "EmployeeId,Name`nE1,x"
$argv=@('-NoProfile','-ExecutionPolicy','Bypass','-File',(Join-Path $root 'mock.ps1'),'-Script',$Script,'-Out',(Join-Path $work 'o8'),'-Term',$t8,'-AdEv',$ad)
$r=(& $exe @argv 2>&1|ForEach-Object{[string]$_}) -join "`n";Check 'missing termination date column stops' ($r -match "no 'TerminationDate' column") $r
Check 'stops create no run folders' (-not (Test-Path (Join-Path $work 'o3')) -and -not (Test-Path (Join-Path $work 'o4')) -and -not (Test-Path (Join-Path $work 'o5')) -and -not (Test-Path (Join-Path $work 'o7')) -and -not (Test-Path (Join-Path $work 'o8')) -and -not (Test-Path (Join-Path $work 'o9')))

# 8. capture access + explicitly narrowed statuses (SUSPENDED left out)
$o6=Join-Path $work 'o6';$r=Run $o6 $ad @('-Capture','-St','PASSWORD_EXPIRED,PROVISIONED,ACTIVE')
Check 'capture run finishes' ($r -match 'FINISHED') $r
$m=@(Import-Csv (Join-Path (RunDir $o6) 'clearance-manifest.csv'))
$h=@(Import-Csv (Join-Path (RunDir $o6) 'all-rows.csv')|Where-Object{$_.EmployeeId -eq 'E25'})
Check 'narrowed statuses hold SUSPENDED' ($h.Count -eq 1 -and $h[0].HoldReasons -eq 'STATUS_NOT_ALLOWED_SUSPENDED') ($h|Out-String)
Check 'manifest has 13 accounts with access detail' ($m.Count -eq 13 -and @($m|Where-Object{$_.AppLinkCount -eq '2' -and $_.OktaGroupCount -eq '1'}).Count -eq 13) "rows=$($m.Count)"

# 9. admin-role check skipped: no per-user role reads; cleared rows note ADMIN_NOT_CHECKED
$o9=Join-Path $work 'o9';$r=Run $o9 $ad @('-SkipAdmin')
Check 'skip admin: run finishes with no role reads' ($r -match 'FINISHED' -and $r -notmatch '/roles=') $r
$m9=@(Import-Csv (Join-Path (RunDir $o9) 'clearance-manifest.csv'))
Check 'skip admin: same 14 accounts, all noted ADMIN_NOT_CHECKED' ($m9.Count -eq 14 -and @($m9|Where-Object{$_.Notes -match 'ADMIN_NOT_CHECKED'}).Count -eq 14) "rows=$($m9.Count)"

# 10. admin export supplied: no per-user role reads; export drives the note
$admCsv=Join-Path $work 'admins.csv';@([pscustomobject]@{UserId=$m9[0].OktaUserId})|Export-Csv -LiteralPath $admCsv -NoTypeInformation -Encoding UTF8
$o10=Join-Path $work 'o10';$r=Run $o10 $ad @('-Admin',$admCsv)
Check 'admin export: run finishes with no role reads' ($r -match 'FINISHED' -and $r -notmatch '/roles=') $r
$a10=@(Import-Csv (Join-Path (RunDir $o10) 'all-rows.csv')|Where-Object{$_.OktaUserId -eq $m9[0].OktaUserId})
Check 'admin export: listed admin is flagged' ($a10.Count -ge 1 -and $a10[0].Notes -match 'ADMIN') ($a10|Out-String)

# 11. control: default run still reads roles
Check 'default run reads roles' ($script:firstRun -match '/roles=') ''

# 12. same-day index reuse: a second run today skips the Okta download, same result
$r=Run $o9 $ad @('-SkipAdmin','-ReuseIndex')
$new=@(Get-ChildItem -LiteralPath $o9 -Directory|Sort-Object Name -Descending)[0].FullName
Check 'reuse: no user listing, run finishes' ($r -match 'FINISHED' -and $r -notmatch '/api/v1/users=') $r
$m12=@(Import-Csv (Join-Path $new 'clearance-manifest.csv'));$rj=Get-Content (Join-Path $new 'run.json') -Raw|ConvertFrom-Json
Check 'reuse: same 14 accounts, source recorded' ($m12.Count -eq 14 -and [string]$rj.IndexReusedFrom -like '*run-*') "rows=$($m12.Count)"
$r=SelfCheck $new
Check 'reuse: self-check passes on the reused-index run' ($r -match 'ALL CHECKS PASSED') $r

# 13. an index finished on an earlier day is not reused
$o13=Join-Path $work 'o13';$r=Run $o13 $ad @('-SkipAdmin')
$first=@(Get-ChildItem -LiteralPath $o13 -Directory)[0].FullName;$cj=Join-Path $first 'okta-index-checkpoint.json'
$c=Get-Content $cj -Raw|ConvertFrom-Json;$c.FinishedUtc=[DateTime]::UtcNow.AddDays(-2).ToString('o');$c|ConvertTo-Json|Set-Content -LiteralPath $cj -Encoding ASCII
Start-Sleep -Seconds 1
$r=Run $o13 $ad @('-SkipAdmin','-ReuseIndex')
Check 'reuse: older index ignored, full download done' ($r -match 'FINISHED' -and $r -match '/api/v1/users=' -and -not (Get-Content (Join-Path @(Get-ChildItem -LiteralPath $o13 -Directory|Sort-Object Name -Descending)[0].FullName 'run.json') -Raw).Contains('IndexReusedFrom')) $r

# 14. multi-AD helper: lists every AD account per employee and classifies the pattern (Get-ADUser mocked)
$tool=Join-Path $root 'Get-MultiAdAccounts.ps1'
$ErrorActionPreference='Continue';$r=(& $exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root 'mock-ad.ps1') -Tool $tool -RunFolder $run 2>&1|ForEach-Object{[string]$_}) -join "`n";$ErrorActionPreference='Stop';$rTool=$r
$me=@(Import-Csv (Join-Path $run 'multi-ad-employees.csv'))
$pat=(@($me|Sort-Object EmployeeId|ForEach-Object{$_.EmployeeId+':'+$_.Pattern+':'+$_.State}) -join ',')
Check 'multi-AD helper classifies every pattern' ($pat -eq 'E32:SAME_NAME_IN_SEVERAL_DOMAINS:ALL_DISABLED,E33:DIFFERENT_NAMES:SOME_ENABLED,E37:EMPLOYEE_NUMBER_ACCOUNT_PLUS_ONE:ALL_DISABLED,E38:SAME_PERSON_SIMILAR_NAMES:ALL_DISABLED,E39:NOT_FOUND_NOW:-,E4:SAME_PERSON_ADMIN_OR_SECONDARY:ALL_DISABLED') $pat
Check 'multi-AD helper marks a failed lookup incomplete' ((@($me|Where-Object{$_.LookupComplete -eq 'NO'}|ForEach-Object{$_.EmployeeId}) -join ',') -eq 'E39') ''

# 15. reconciliation with the multi-AD lookup as AD evidence
$mcsv=Join-Path $run 'multi-ad-employees.csv'
$o15=Join-Path $work 'o15';$r=Run $o15 $ad @('-AdMulti',$mcsv)
$x15=@(Import-Csv (Join-Path (RunDir $o15) 'all-rows.csv'))
$g15=(@($x15|Where-Object{@('E4','E33','E37','E38','E39') -contains $_.EmployeeId}|ForEach-Object{$_.EmployeeId+'|'+$_.ClearancePath+'|'+$_.HoldReasons+'|'+$_.Notes}) -join ',')
Check 'multi-AD lookup: one-person all-disabled clear; failed lookup and enabled stay held' ($g15 -ceq 'E4|HR_TERMINATED||ALL_AD_ACCOUNTS_DISABLED;AD_MULTI_LOOKUP,E33|HOLD|AD_ENABLED|,E37|HR_TERMINATED||ALL_AD_ACCOUNTS_DISABLED;AD_MULTI_LOOKUP,E38|HR_TERMINATED||ALL_AD_ACCOUNTS_DISABLED;AD_MULTI_LOOKUP,E39|HOLD|AD_MULTI_LOOKUP_INCOMPLETE|AD_MULTI_LOOKUP') $g15
$r=SelfCheck (RunDir $o15)
Check 'multi-AD lookup: self-check passes' ($r -match 'ALL CHECKS PASSED') $r
$old15=Join-Path $work 'old-multi.csv';$mm=@(Import-Csv $mcsv);$mm|ForEach-Object{$_.LookupUtc=[DateTime]::UtcNow.AddDays(-10).ToString('o')};$mm|Export-Csv -LiteralPath $old15 -NoTypeInformation -Encoding UTF8
$o16=Join-Path $work 'o16';$r=Run $o16 $ad @('-AdMulti',$old15)
$x16=@(Import-Csv (Join-Path (RunDir $o16) 'all-rows.csv')|Where-Object{$_.EmployeeId -eq 'E4'})
Check 'multi-AD lookup older than 7 days is ignored' ($x16[0].HoldReasons -eq 'AD_MULTIPLE_AD_ACCOUNTS') ($x16|Out-String)
Check 'multi-AD helper screen output has no identifiers' ($rTool -match 'Pattern x state' -and -not ($rTool -match 'jsmith|kdoe|lroe|pbrown|qwhite|\bE\d+\b')) $rTool

Write-Host "---- $script:fail failure(s)"
exit $script:fail

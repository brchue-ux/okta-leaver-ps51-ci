param($State,$Out,$ArgsFile,$Confirm='',$Switches='')
# Stateful fake Okta + AD for the deactivation engine. Okta state is kept in $State (JSON) across runs.
$ErrorActionPreference='Stop'
$global:StatePath=$State
$global:S=Get-Content -LiteralPath $State -Raw|ConvertFrom-Json
$global:ConfirmText=$Confirm
$global:calls=@{};$global:reads=@{}
function global:Save-MockState{($global:S|ConvertTo-Json -Depth 12)|Set-Content -LiteralPath $global:StatePath -Encoding UTF8}
$global:Answers=New-Object System.Collections.Generic.Queue[string];if($global:S.PSObject.Properties['answers']){foreach($x in @($global:S.answers)){$global:Answers.Enqueue([string]$x)}}
function global:Read-Host { param($Prompt,[switch]$AsSecureString) if($AsSecureString){ConvertTo-SecureString 'x' -AsPlainText -Force}elseif($global:Answers.Count -gt 0){$global:Answers.Dequeue()}else{$global:ConfirmText} }
function global:Start-Sleep { param($Seconds,$Milliseconds) }
function global:Invoke-RestMethod { param($Method,$Uri,$TimeoutSec) [pscustomobject]@{id=[string]$global:S.orgId;_links=[pscustomobject]@{organization=[pscustomobject]@{href='https://t.okta.com'}}} }
function global:Get-ADUser { param($LDAPFilter,$Properties,$Server)
 $emp=([regex]::Match($LDAPFilter,'\(employeeID=([^)]*)\)')).Groups[1].Value
 $global:calls['AD']=1+[int]$global:calls['AD']
 if($global:S.PSObject.Properties['adDown'] -and $global:S.adDown){throw 'The server is not operational'}
 $a=$global:S.ad.PSObject.Properties[$emp]
 if($null -eq $a){return}
 if([string]$a.Value -eq 'FAIL'){throw 'AD server unavailable'}
 foreach($x in @($a.Value)){[pscustomobject]@{employeeID=$emp;SamAccountName=[string]$x.sam;Enabled=[bool]$x.enabled}}
}
function global:MockFail($code,$reset=0){$ex=New-Object System.Exception ("HTTP "+$code);$h=@{};if($reset){$h['X-Rate-Limit-Reset']=[string]$reset};$ex|Add-Member -NotePropertyName Response -NotePropertyValue ([pscustomobject]@{StatusCode=[int]$code;Headers=$h});throw $ex}
function global:MockUser($id){foreach($u in $global:S.users){if($u.id -ceq $id){return $u}};return $null}
function global:MockPublic($u){$o=[ordered]@{};foreach($p in $u.PSObject.Properties){if(-not $p.Name.StartsWith('_')){$o[$p.Name]=$p.Value}};return $o}
function global:Take-Inject($id,$what){
 $p=$global:S.inject.PSObject.Properties[$id];if($null -eq $p){return $false}
 $list=@($p.Value);if($list -notcontains $what){return $false}
 $rest=@($list|Where-Object{$_ -ne $what});$global:S.inject.$id=$rest;Save-MockState;return $true
}
function global:Invoke-WebRequest { param($Method,$Uri,$Headers,$Body,$ContentType,[switch]$UseBasicParsing,$TimeoutSec,$ErrorAction)
 $u=[uri]$Uri;$path=$u.AbsolutePath;$q=[uri]::UnescapeDataString($u.Query);$hdr=@{}
 $key="$Method "+($path -replace '00u\w{17}','{id}' -replace '0oa\w{17}','{app}');$global:calls[$key]=1+[int]$global:calls[$key]
 $now=[DateTime]::UtcNow.AddSeconds([double]$global:S.clockSkewSeconds)
 $hdr['Date']=$now.ToString('r');$hdr['X-Rate-Limit-Remaining']='500';$hdr['X-Rate-Limit-Limit']='600';$hdr['X-Rate-Limit-Reset']=[string]([DateTimeOffset]::UtcNow.ToUnixTimeSeconds()+30)
 $data=$null;$status=200
 if($Method -eq 'GET'){
  if($path -eq '/api/v1/users/me'){$data=[ordered]@{id=[string]$global:S.meId;profile=@{login='token.owner@example.com'}}}
  elseif($path -eq '/api/v1/api-tokens'){if($global:S.tokens403){MockFail 403};$data=@($global:S.tokens)}
  elseif($path -eq '/api/v1/users'){
   $m=[regex]::Match($q,'profile\.employeeNumber eq "([^"]*)"');if(-not $m.Success){throw "bad search $q"}
   $data=@($global:S.users|Where-Object{[string]$_.profile.employeeNumber -ceq $m.Groups[1].Value}|ForEach-Object{MockPublic $_})
  }
  elseif($path -eq '/api/v1/apps'){
   $m=[regex]::Match($q,'user\.id eq "([^"]*)"');$x=MockUser $m.Groups[1].Value
   $data=@();if($null -ne $x -and $x.status -ne 'DEPROVISIONED'){$data=@($x._apps|ForEach-Object{[ordered]@{id=$_.id;label=$_.label;name='bookmark'}})}
  }
  elseif($path -match '^/api/v1/apps/(0oa\w{17})/users/(00u\w{17})$'){
   $x=MockUser $Matches[2];$ap=$Matches[1];$hit=$null;if($null -ne $x){$hit=@($x._apps|Where-Object{$_.id -eq $ap})|Select-Object -First 1}
   if($null -eq $hit){MockFail 404};$data=[ordered]@{id=$x.id;scope=$hit.scope}
  }
  elseif($path -match '^/api/v1/users/(00u\w{17})/groups$'){$x=MockUser $Matches[1];$data=@($x._groups|ForEach-Object{[ordered]@{id=$_;type='OKTA_GROUP';profile=@{name="g-$_"}}})}
  elseif($path -match '^/api/v1/users/(00u\w{17})/roles$'){$x=MockUser $Matches[1];if(Take-Inject $x.id 'roles403'){MockFail 403};$data=@($x._roles|ForEach-Object{@{type=$_}})}
  elseif($path -match '^/api/v1/users/(00u\w{17})$'){
   $x=MockUser $Matches[1];if($null -eq $x){MockFail 404}
   $global:reads[$x.id]=1+[int]$global:reads[$x.id]
   if($global:reads[$x.id] -ge 2 -and (Take-Inject $x.id 'empno-after-plan')){$x.profile.employeeNumber='CHANGED';Save-MockState}
   if(Take-Inject $x.id 'read-timeout'){throw 'The operation has timed out'}
   $data=MockPublic $x
  }
  else{MockFail 404}
 }elseif($Method -eq 'POST'){
  if($path -notmatch '^/api/v1/users/(00u\w{17})/lifecycle/(suspend|unsuspend|deactivate)$'){throw "unexpected POST $path"}
  $x=MockUser $Matches[1];$verb=$Matches[2]
  if($null -eq $x){MockFail 404}
  if(Take-Inject $x.id 'post401'){MockFail 401}
  if(Take-Inject $x.id 'post403'){MockFail 403}
  if(Take-Inject $x.id 'post429'){MockFail 429 ([DateTimeOffset]::UtcNow.ToUnixTimeSeconds()+5)}
  if(Take-Inject $x.id 'post500'){MockFail 500}
  if(Take-Inject $x.id 'post400always'){$global:S.inject.($x.id)=@('post400always');Save-MockState;MockFail 400}
  if(Take-Inject $x.id 'deprov-race'){$x.status='DEPROVISIONED';Save-MockState;MockFail 404}
  $applyThenTimeout=Take-Inject $x.id 'timeout-applied'
  switch($verb){
   'suspend'{if($x.status -ne 'ACTIVE'){MockFail 400};$x.status='SUSPENDED'}
   'unsuspend'{if($x.status -ne 'SUSPENDED'){MockFail 400};$x.status='ACTIVE'}
   'deactivate'{if($x.status -eq 'DEPROVISIONED'){MockFail 404};$x.status='DEPROVISIONED';$x._apps=@(@($x._apps)|Where-Object{$_.scope -ne 'USER'})}
  }
  Save-MockState
  if($applyThenTimeout){throw 'The operation has timed out'}
  $data=@{}
 }elseif($Method -eq 'DELETE'){
  if($path -notmatch '^/api/v1/users/(00u\w{17})/sessions$'){throw "unexpected DELETE $path"}
  $status=204
 }else{throw "unexpected method $Method"}
 $content='';if($null -ne $data){$content=ConvertTo-Json -InputObject $data -Depth 9}
 [pscustomobject]@{Content=$content;Headers=$hdr;StatusCode=$status}
}
$a=@{};$j=Get-Content -LiteralPath $ArgsFile -Raw|ConvertFrom-Json;foreach($p in $j.PSObject.Properties){if($p.Value -is [array]){$a[$p.Name]=[string[]]@($p.Value)}else{$a[$p.Name]=$p.Value}}
foreach($sw in ($Switches -split ",")){if($sw){$a[$sw]=$true}}
try{ & (Join-Path $PSScriptRoot $global:S.script) -OutputRoot $Out @a 3>$null | Out-Null; 'FINISHED' }catch{ "STOPPED: $($_.Exception.Message)"; $_.ScriptStackTrace }
"calls: " + (($global:calls.GetEnumerator()|Sort-Object Name|ForEach-Object{"$($_.Name)=$($_.Value)"}) -join ' ' )

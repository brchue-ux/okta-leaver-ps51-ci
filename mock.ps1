param($Script,$Out,$Term,$AdEv,$Org='00oGOOD',$Resume='',$FailPage=0,[switch]$Capture,[switch]$SkipAdmin,[switch]$ReuseIndex,$AdMulti='',$Admin='',$St='',$Tz='Eastern Standard Time',$Fmt='yyyy-MM-dd')
$ErrorActionPreference='Stop'
function global:Read-Host { ConvertTo-SecureString 'x' -AsPlainText -Force }
function global:Start-Sleep { param($Seconds,$Milliseconds) }
function global:Invoke-RestMethod { [pscustomobject]@{id='00oGOOD';_links=[pscustomobject]@{organization=[pscustomobject]@{href='https://t.okta.com'}}} }
function global:I([string]$s){ $x=($s -replace '[^A-Za-z0-9]','') ; '00u'+($x+('z'*17)).Substring(0,17) }
function U($key,$emp,$status='PASSWORD_EXPIRED',$last='2026-01-05T10:00:00.000Z',$prov='ACTIVE_DIRECTORY',$created='2020-01-01T09:00:00.000Z',$activated='2020-01-02T09:00:00.000Z'){ $p=@{firstName='A'};if($null -ne $emp){$p.employeeNumber=$emp}; [ordered]@{id=(I $key);status=$status;created=$created;activated=$activated;lastLogin=$last;statusChanged='2026-02-01T00:00:00.000Z';profile=$p;credentials=@{provider=@{type=$prov;name='corp.example'}}} }
$global:users=New-Object System.Collections.Generic.List[object]
for($n=0;$n -lt 450;$n++){$global:users.Add((U ("fill$n") ("F$n") 'ACTIVE'))}
foreach($x in @((U 'e1' 'E1'),(U 'e2' 'E2' 'ACTIVE'),(U 'e3' 'E3'),(U 'e4' 'E4'),(U 'e5' 'E5'),(U 'e6a' 'E6'),(U 'e6b' 'E6'),(U 'e9' 'E9'),(U 'e10' 'E10'),(U 'e11' 'E11'),(U 'e12' 'E12'),(U 'e13' 'E13'),(U 'e14' 'E14'),(U 'e15' 'E15' 'PROVISIONED' '2026-06-01T10:00:00.000Z'),(U 'e16' '16'),(U 'e17' 'E17'),(U 'e18' 'e18'),(U 'e19' 'E19' 'PASSWORD_EXPIRED' $null),(U 'e20' 'E20'),(U 'e21' 'E21'),(U 'e22' 'E22'),(U 'e23' 'E23'),(U 'e24' 'E24'),(U 'e25' 'E25' 'SUSPENDED'),(U 'e27a' 'E27'),(U 'e28' 'E28'),(U 'svc1' $null 'ACTIVE' $null 'OKTA'),(U 'svc2' $null 'ACTIVE' $null 'OKTA'))){$global:users.Insert(100,$x)}
$recent=[DateTime]::UtcNow.AddDays(-20).ToString('yyyy-MM-ddT10:00:00.000Z')
foreach($x in @((U 'e29' 'E29' 'ACTIVE' '2026-01-05T10:00:00.000Z' 'OKTA' '2026-05-01T09:00:00.000Z' '2026-05-02T09:00:00.000Z'),(U 'e30' 'E30' 'ACTIVE' '2026-01-05T10:00:00.000Z' 'OKTA' '2020-01-01T09:00:00.000Z' '2026-06-01T09:00:00.000Z'),(U 'e31' 'E31' 'ACTIVE' $recent 'OKTA'),(U 'e32' 'E32' 'ACTIVE' '2026-01-05T10:00:00.000Z' 'OKTA'),(U 'e33' 'E33'),(U 'e34' 'E34'),(U 'e35' 'E35'),(U 'e36' 'E36'),(U 'e37' 'E37'),(U 'e38' 'E38'),(U 'e39' 'E39'),(U 'e40a' 'E40'),(U 'e40b' 'E40'),(U 'e40c' 'E40'),(U 'e40d' 'E40'),(U 'e40e' 'E40'),(U 'e40f' 'E40'))){$global:users.Add($x)}
$global:deprov=@((U 'e8' 'E8' 'DEPROVISIONED'),(U 'e26a' 'E26' 'DEPROVISIONED'),(U 'e26b' 'E26' 'DEPROVISIONED'),(U 'e27b' 'E27' 'DEPROVISIONED'))
$global:live=@{}; foreach($u in $global:users){$global:live[$u.id]=$u};foreach($u in $global:deprov){$global:live[$u.id]=$u}
$c=[ordered]@{};foreach($k in $global:live[(I 'e10')].Keys){$c[$k]=$global:live[(I 'e10')][$k]};$c.profile=@{employeeNumber='OTHER'};$global:live[(I 'e10')]=$c
$global:live.Remove((I 'e14'))
$global:FailPage=[int]$FailPage;$global:n429=0;$global:calls=@{}
function global:Invoke-WebRequest { param($Method,$Uri,$Headers,[switch]$UseBasicParsing,$TimeoutSec,$ErrorAction)
 if($Method -ne 'GET'){throw 'NON-GET'}
 $pq=([uri]$Uri).PathAndQuery;$path=([uri]$Uri).AbsolutePath;$link='';$hdr=@{}
 function Fail($code){$ex=New-Object System.Exception ("HTTP "+$code); $ex | Add-Member -NotePropertyName Response -NotePropertyValue ([pscustomobject]@{StatusCode=[int]$code;Headers=@{}}); throw $ex}
 $key=$path -replace '00u\w+','{id}';$global:calls[$key]=1+[int]$global:calls[$key]
 if($path -eq '/api/v1/users'){
  if($pq -match 'search='){ if($pq -notmatch 'status%20eq%20%22DEPROVISIONED%22'){throw "bad search $pq"}; $d=$global:deprov }
  else{
   $after=0;if($pq -match 'after=(\d+)'){$after=[int]$Matches[1]}
   $pageNo=[int]($after/200)+1
   if($pageNo -eq $global:FailPage){Fail 500}
   if($pageNo -eq 2 -and $global:n429++ -lt 1){Fail 429}
   $d=@($global:users | Select-Object -Skip $after -First 200)
   if($after+200 -lt $global:users.Count){$link='<https://t.okta.com/api/v1/users?after='+($after+200)+'&limit=200>; rel="next"'}
   $hdr=@{'X-Rate-Limit-Remaining'='5';'X-Rate-Limit-Limit'='600';'X-Rate-Limit-Reset'=[string]([DateTimeOffset]::UtcNow.ToUnixTimeSeconds()+3)}
  }
  $content=ConvertTo-Json -InputObject @($d) -Depth 9
 } else {
  $d=switch -regex ($path){
   '^/api/v1/users/00ue9z+$' {Fail 403}
   '/roles$' {if($path -match '00ue1z'){,@(@{type='SUPER_ADMIN';assignmentType='USER'})}elseif($path -match '00ue2z'){Fail 403}else{,@()};break}
   '/appLinks$' {,@(@{appInstanceId='a'},@{appInstanceId='a'},@{appInstanceId='b'});break}
   '/groups$' {,@(@{id='00gAAAAAAAAAAAAAAAAA';type='OKTA_GROUP'},@{id='00gBBBBBBBBBBBBBBBBB';type='APP_GROUP'});break}
   '^/api/v1/users/(00u\w+)$' {$x=$global:live[$Matches[1]];if($null -eq $x){Fail 404};$x;break}
   default {Fail 404}
  }
  $content=ConvertTo-Json -InputObject $d -Depth 9
 }
 $hdr.Link=$link
 [pscustomobject]@{Content=$content;Headers=$hdr;StatusCode=200}
}
$a=@{};if($Resume){$a.ResumeRunFolder=$Resume};if($Capture){$a.CaptureAccess=$true};if($SkipAdmin){$a.SkipAdminRoleCheck=$true};if($ReuseIndex){$a.ReuseSameDayIndex=$true};if($AdMulti){$a.AdMultiAccountCsv=$AdMulti};if($Admin){$a.AdminEvidenceCsv=$Admin};if($St){$a.AllowedStatuses=$St}
try{ & (Join-Path $PSScriptRoot $Script) -OktaUrl https://t.okta.com -ExpectedOrgId $Org -BusinessTimeZone $Tz -TerminationDateFormat $Fmt -TerminationCsv $Term -AdEvidenceCsv $AdEv -OutputRoot $Out -MaxRequestsPerMinute 3000 @a 6>$null 3>$null | Out-Null; 'FINISHED' }catch{ "STOPPED: $($_.Exception.Message)"; $_.ScriptStackTrace }
"calls: " + (($global:calls.GetEnumerator()|Sort-Object Name|ForEach-Object{"$($_.Name)=$($_.Value)"}) -join ' ' )

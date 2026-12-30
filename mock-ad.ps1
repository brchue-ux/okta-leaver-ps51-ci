param($Tool,$RunFolder)
$ErrorActionPreference='Stop'
function global:Get-ADUser { param($Filter,$LDAPFilter,$Properties,$Server)
 $ids=@([regex]::Matches($LDAPFilter,'\(employeeID=([^)]*)\)')|ForEach-Object{$_.Groups[1].Value})
 if($ids -contains 'E39'){throw 'server down'}
 function A($id,$sam,$en){[pscustomobject]@{employeeID=$id;SamAccountName=$sam;UserPrincipalName="$sam@corp.example";Enabled=$en;DistinguishedName="CN=$sam,DC=corp";whenCreated=[datetime]'2019-05-01';lastLogonTimestamp=$null;ObjectGUID=[guid]::NewGuid()}}
 foreach($id in $ids){
  switch($id){
   'E4'  {A $id 'jsmith' $false;A $id 'adm.jsmith' $false}
   'E32' {A $id 'kdoe' $false;A $id 'kdoe' $false}
   'E33' {A $id 'lroe' $false;A $id 'mpoe' $true}
   'E36' {1..7|ForEach-Object{A $id ("temp$_") $false}}
   'E37' {A $id 'e37' $false;A $id 'pbrown' $false}
   'E38' {A $id 'qwhite' $false;A $id 'q.white2' $false}
   default {}
  }
 }
}
& $Tool -RunFolder $RunFolder

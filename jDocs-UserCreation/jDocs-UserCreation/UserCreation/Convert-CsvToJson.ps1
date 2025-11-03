<#
.SYNOPSIS
  Convert users-template-filled.csv to jDocs JSON with arrays for
  Roles / UserTargets / UserDocumentDefinitions / UserGroups
  (arrays even when there is only one item).

.DESCRIPTION
  - Windows PowerShell 5.1 safe (no COM/modules)
  - Auto-detect delimiter (; or ,)
  - Multi-value support (split by ; or ,). Pairs Name/Id by index.
  - Coerces IDs to int, IsActive to bool
  - PrimaryUserGroup -> { value, label }, PrimaryUserTarget -> { label, value }
#>

[CmdletBinding()]
param(
  [Parameter(Mandatory = $true)] [string]$CsvPath,
  [Parameter(Mandatory = $true)] [string]$JsonOutPath
)

function W-Info($m){ Write-Host "[INFO ] $m" -ForegroundColor White }
function W-Ok  ($m){ Write-Host "[OK   ] $m" -ForegroundColor Green }
function W-Err ($m){ Write-Host "[ERROR] $m" -ForegroundColor Red }

function To-IntOr0([object]$x){
  if ($null -eq $x) { return 0 }
  $s = [string]$x
  if ([string]::IsNullOrWhiteSpace($s)) { return 0 }
  $n = $s -as [int]
  if ($n -ne $null) { return [int]$n } else { return 0 }
}

function To-Bool([object]$x){
  if ($null -eq $x) { return $false }
  $s = ([string]$x).Trim().ToLower()
  return ($s -match '^(true|1|yes|y)$')
}

function Get-Delimiter([string]$path){
  $first = Get-Content -Path $path -Encoding UTF8 -TotalCount 1
  if ($first -and ($first -match ';') -and ($first.Split(';').Count -gt $first.Split(',').Count)) { return ';' }
  return ','
}

# Split by ; or , ; strip quotes; ALWAYS return array of strings
function Split-List([string]$s){
  if ([string]::IsNullOrWhiteSpace($s)) { return @() }
  $items = ($s -split '[;,]') | ForEach-Object {
    $t = $_.Trim()
    if ($t.StartsWith('"') -and $t.EndsWith('"')) { $t = $t.Trim('"') }
    if ($t.StartsWith("'") -and $t.EndsWith("'")) { $t = $t.Trim("'") }
    $t.Trim()
  } | Where-Object { $_ -and ($_ -ne '') }
  return @($items)
}

# Pair Name+Id lists by index; missing Ids -> 0 ; return PSCustomObject[]
function Pair-NameId([string]$names,[string]$ids){
  $nList = @(Split-List $names)
  $iList = @(Split-List $ids | ForEach-Object { To-IntOr0 $_ })
  $out = @()
  for ($i=0; $i -lt $nList.Count; $i++){
    $name = $nList[$i]
    $id   = if ($i -lt $iList.Count) { [int]$iList[$i] } else { 0 }
    $out += [pscustomobject]([ordered]@{ Name = $name; Id = $id })
  }
  return @($out)
}

try{
  if (-not (Test-Path $CsvPath)) { throw "CSV file not found: $CsvPath" }
  $delim = Get-Delimiter -path $CsvPath
  W-Info "Reading CSV: $CsvPath (Delimiter '$delim')"

  $rows  = Import-Csv -Path $CsvPath -Delimiter $delim
  $users = New-Object System.Collections.Generic.List[object]

  foreach($r in $rows){
    $first = [string]$r.FirstName
    $last  = [string]$r.LastName
    $email = [string]$r.Email
    if ([string]::IsNullOrWhiteSpace($email) -and [string]::IsNullOrWhiteSpace($first)) { continue }

    $userName = [string]$r.UserName
    if ([string]::IsNullOrWhiteSpace($userName) -and $email) { $userName = ($email -split '@')[0] }

    $phone      = [string]$r.PhoneNumber
    $isActive   = To-Bool   $r.IsActive
    $bankUnitId = To-IntOr0 $r.BankUnitId

    # Build arrays and FORCE them to [object[]] so JSON always uses brackets
    $rolesArr   = [object[]](Pair-NameId $r.RoleName  $r.RoleId)
    $targetsArr = [object[]](Pair-NameId $r.TargetName $r.TargetId)
    $docsArr    = [object[]](Pair-NameId $r.DocumentDefinitionName $r.DocumentDefinitionId)
    $groupsArr  = [object[]](Pair-NameId $r.UserGroupName $r.UserGroupId)

    # Primary Ids: explicit > first in list > 0
    $primaryGroupId  = To-IntOr0 $r.PrimaryGroupId
    if ($primaryGroupId -eq 0 -and $groupsArr.Count  -gt 0) { $primaryGroupId  = [int]$groupsArr[0].Id }

    $primaryTargetId = To-IntOr0 $r.PrimaryTargetId
    if ($primaryTargetId -eq 0 -and $targetsArr.Count -gt 0) { $primaryTargetId = [int]$targetsArr[0].Id }

    # Labels: explicit > match chosen Id > first name
    $pugLabel = [string]$r.PrimaryUserGroupName
    if ([string]::IsNullOrWhiteSpace($pugLabel) -and $groupsArr.Count -gt 0){
      $pugLabel = ($groupsArr | Where-Object { $_.Id -eq $primaryGroupId } | Select-Object -First 1).Name
      if (-not $pugLabel) { $pugLabel = $groupsArr[0].Name }
    }

    $putLabel = [string]$r.PrimaryUserTargetName
    if ([string]::IsNullOrWhiteSpace($putLabel) -and $targetsArr.Count -gt 0){
      $putLabel = ($targetsArr | Where-Object { $_.Id -eq $primaryTargetId } | Select-Object -First 1).Name
      if (-not $putLabel) { $putLabel = $targetsArr[0].Name }
    }

    $userObj = [pscustomobject]([ordered]@{
      FirstName  = $first
      LastName   = $last
      UserName   = $userName
      Email      = $email
      PhoneNumber= $phone
      IsActive   = [bool]$isActive
      BankUnitId = [int]$bankUnitId
      PrimaryGroupId  = [int]$primaryGroupId
      PrimaryTargetId = [int]$primaryTargetId
      Roles      = $rolesArr
      UserTargets= $targetsArr
      UserDocumentDefinitions = $docsArr
      UserGroups = $groupsArr
      PrimaryUserGroup  = [pscustomobject]([ordered]@{ value = [int]$primaryGroupId; label = $pugLabel })
      PrimaryUserTarget = [pscustomobject]([ordered]@{ label = $putLabel; value = [int]$primaryTargetId })
    })

    $users.Add($userObj) | Out-Null
  }

  $json = @{ users = $users } | ConvertTo-Json -Depth 100
  $outDir = Split-Path -Parent $JsonOutPath
  if ($outDir -and -not (Test-Path $outDir)) { New-Item -ItemType Directory -Path $outDir -Force | Out-Null }
  $json | Out-File -FilePath $JsonOutPath -Encoding UTF8
  W-Ok "JSON written: $JsonOutPath"
}
catch{
  W-Err $_.Exception.Message
  if ($_.ScriptStackTrace) { W-Err $_.ScriptStackTrace }
  exit 1
}

<# 
"metadata": {
    "description": "Logic App – Device inactivity report with email notification",
    "disclaimer": "THIS SAMPLE CODE IS PROVIDED FOR THE PURPOSE OF ILLUSTRATION ONLY AND IS NOT INTENDED TO BE USED IN A PRODUCTION ENVIRONMENT. THIS SAMPLE CODE AND ANY RELATED INFORMATION ARE PROVIDED \"AS IS\" WITHOUT WARRANTY OF ANY KIND, EITHER EXPRESSED OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE IMPLIED WARRANTIES OF MERCHANTABILITY AND/OR FITNESS FOR A PARTICULAR PURPOSE.\n\nMicrosoft grants you a nonexclusive, royalty-free right to use and modify the Sample Code and to reproduce and distribute the object code form of the Sample Code, provided that you agree:\n(i) not to use Microsoft’s name, logo, or trademarks to market your software product in which the Sample Code is embedded;\n(ii) to include a valid copyright notice on your software product in which the Sample Code is embedded; and\n(iii) to indemnify, hold harmless, and defend Microsoft and its suppliers from and against any claims or lawsuits, including attorneys’ fees, that arise or result from the use or distribution of the Sample Code."
  }
#>


Write-Host "Logic App Managed Identity -> Microsoft Graph App Role Assignment (Cloud Shell safe)" -ForegroundColor Cyan

# 1) Prompt for Logic App name only
$logicAppName = Read-Host "Enter the Logic App name"

# 2) Azure login (device code)
Write-Host "`nAzure login (device authentication)..." -ForegroundColor Cyan
Connect-AzAccount -UseDeviceAuthentication -ErrorAction Stop | Out-Null

# 3) Find Logic App by name across accessible subscriptions
Write-Host "`nSearching for Logic App '$logicAppName' across subscriptions..." -ForegroundColor Cyan
$la = Get-AzResource -ResourceType "Microsoft.Logic/workflows" -Name $logicAppName -ErrorAction Stop | Select-Object -First 1

if (-not $la) { throw "Logic App '$logicAppName' not found in subscriptions you can access." }

$resourceId = $la.ResourceId
Write-Host "Found Logic App: $resourceId" -ForegroundColor Green

# 4) Set context to the Logic App’s subscription
$subId = ($resourceId -split "/")[2]
Set-AzContext -SubscriptionId $subId -ErrorAction Stop | Out-Null

# 5) Get full resource to read managed identity principalId
$laFull = Get-AzResource -ResourceId $resourceId -ExpandProperties -ErrorAction Stop
$principalId = $laFull.Identity.PrincipalId

if (-not $principalId) {
    throw "Managed identity PrincipalId not found. Ensure the Logic App has 'SystemAssigned' identity enabled in the ARM deployment."
}
Write-Host "Managed Identity PrincipalId: $principalId" -ForegroundColor Green

# 6) Get Microsoft Graph access token via Azure CLI (bypasses Connect-MgGraph)
Write-Host "`nGetting Microsoft Graph access token via Azure CLI..." -ForegroundColor Cyan
$token = az account get-access-token --resource "https://graph.microsoft.com" --query accessToken -o tsv

if (-not $token) { throw "Failed to acquire Graph token via az. Ensure az is available and you're signed in." }

$headers = @{
  Authorization = "Bearer $token"
  "Content-Type" = "application/json"
}

# Helper for URL encoding minimal bits
function Encode-Query([string]$s) { [uri]::EscapeDataString($s) }

# 7) Get Microsoft Graph service principal (resource we’re assigning roles *from*)
Write-Host "`nResolving Microsoft Graph service principal..." -ForegroundColor Cyan
$graphSpResp = Invoke-RestMethod -Method GET -Headers $headers -Uri "https://graph.microsoft.com/v1.0/servicePrincipals?`$filter=$(Encode-Query("appId eq '00000003-0000-0000-c000-000000000000'"))&`$select=id,appRoles"
$graphSp = $graphSpResp.value | Select-Object -First 1
if (-not $graphSp) { throw "Could not find Microsoft Graph service principal in tenant." }

$graphSpId = $graphSp.id
$appRoles  = $graphSp.appRoles

# 8) Required Graph APPLICATION permissions (App roles)
$requiredPermissions = @(
 'User.RevokeSessions.All',
 'Directory.Read.All'
)

# 9) Map permission value -> appRoleId
$permToRoleId = @{}
foreach ($perm in $requiredPermissions) {
  $role = $appRoles | Where-Object {
    $_.value -eq $perm -and ($_.allowedMemberTypes -contains "Application")
  } | Select-Object -First 1

  if (-not $role) {
    Write-Warning "AppRole not found for permission '$perm' on Microsoft Graph SP. Skipping."
    continue
  }
  $permToRoleId[$perm] = $role.id
}

if ($permToRoleId.Count -eq 0) { throw "No app roles resolved. Cannot continue." }

# 10) Get existing app role assignments on the Logic App managed identity
Write-Host "`nReading existing app role assignments for managed identity..." -ForegroundColor Cyan
$existingResp = Invoke-RestMethod -Method GET -Headers $headers -Uri "https://graph.microsoft.com/v1.0/servicePrincipals/$principalId/appRoleAssignments?`$select=appRoleId,resourceId"
$existing = @($existingResp.value)

# 11) Assign missing roles (idempotent)
Write-Host "`nAssigning required permissions..." -ForegroundColor Cyan
foreach ($perm in $permToRoleId.Keys) {
  $appRoleId = $permToRoleId[$perm]

  $already = $existing | Where-Object { $_.resourceId -eq $graphSpId -and $_.appRoleId -eq $appRoleId } | Select-Object -First 1
  if ($already) {
    Write-Host "Already assigned: $perm" -ForegroundColor Yellow
    continue
  }

  $body = @{
    principalId = $principalId
    resourceId  = $graphSpId
    appRoleId   = $appRoleId
  } | ConvertTo-Json

  Invoke-RestMethod -Method POST -Headers $headers -Uri "https://graph.microsoft.com/v1.0/servicePrincipals/$principalId/appRoleAssignments" -Body $body | Out-Null
  Write-Host "Assigned: $perm" -ForegroundColor Green
}

# 12) Validate (re-read)
Write-Host "`nValidating assignments..." -ForegroundColor Cyan
$finalResp = Invoke-RestMethod -Method GET -Headers $headers -Uri "https://graph.microsoft.com/v1.0/servicePrincipals/$principalId/appRoleAssignments?`$select=appRoleId,resourceId"
$final = @($finalResp.value)

$missing = @()
foreach ($perm in $permToRoleId.Keys) {
  $roleId = $permToRoleId[$perm]
  $ok = $final | Where-Object { $_.resourceId -eq $graphSpId -and $_.appRoleId -eq $roleId } | Select-Object -First 1
  if (-not $ok) { $missing += $perm }
}

if ($missing.Count -eq 0) {
  Write-Host "`nSUCCESS: All required Graph application permissions are assigned to the Logic App managed identity." -ForegroundColor Green
} else {
  Write-Host "`nFAILED: Missing assignments:" -ForegroundColor Red
  $missing | ForEach-Object { Write-Host " - $_" -ForegroundColor Red }
}
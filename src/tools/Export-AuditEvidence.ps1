<#
.SYNOPSIS
    Exports a scoped, hashed copy of the SMOG audit evidence for an incident, with a manifest and a handling log.

.DESCRIPTION
    Copies the original rows (not summaries) for one time window and, optionally, one user, one record or one request
    into a new case folder:

      user_activity.json    logs.userActivity: every request and sign-in, security, SSN disclosure and service event
      pii_disclosure.json   logs.piiDisclosure: each full-SSN disclosure, written in the same transaction as the reveal
      workflow_event.json   dbo.workflowEvent: approval history of the records in scope
      user_session.json     auth.userSession: sessions in the window. The session token is NOT exported; sessionRef
                            (first 16 hex characters of its SHA-256) is, and matches logs.userActivity.sessionId
      execution_log.json    logs.ExecutionLog: stored-procedure runs and errors (identifiers and counts only)
      audit_health.json     logs.uspGetAuditHealth over the window: heartbeats, missing events, lost events, clock skew.
                            Read this first: it says whether the trail is complete for the window
      manifest.json         case id, scope, source server and database, who exported, when, the database server's clock
                            and its offset from this machine's, each file's row count and SHA-256, and the queries used
      handling-log.txt      chain of custody; append a line each time the folder is copied, opened or handed over

    No file contains an SSN: the audit tables never hold one (see SECURITY-REVIEW.md, Part 4). The files are marked
    read-only. The source rows are not changed; the originals stay in the database.

    Run it as an investigator who can read logs, dbo and auth (db_owner, or readOnlyRole plus SELECT on auth.userSession).
    Write the case folder to the approved incident repository, not a personal drive.

.EXAMPLE
    .\Export-AuditEvidence.ps1 -Server '.\PORTAL' -Database SMOG -CaseId INC-2026-014 `
        -FromUtc '2026-12-05T13:00:00Z' -ToUtc '2026-12-05T15:00:00Z' -UserName manager -OutputRoot 'E:\Incidents'

.EXAMPLE
    .\Export-AuditEvidence.ps1 -Server sql01 -CaseId INC-2026-015 -FromUtc 2026-12-01 -ToUtc 2026-12-06 `
        -EntityType PERMIT -EntityId 3 -OutputRoot '\\evidence\smog'
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string] $Server,
    [string] $Database = 'SMOG',
    [Parameter(Mandatory)] [ValidatePattern('^[A-Za-z0-9._-]{1,64}$')] [string] $CaseId,
    [Parameter(Mandatory)] [DateTime] $FromUtc,
    [Parameter(Mandatory)] [DateTime] $ToUtc,
    [string] $UserName,
    [int] $AppUserId,
    [ValidateSet('PERMIT', 'LICENSE', 'USER', 'VIOLATION', 'BOND')] [string] $EntityType,
    [int] $EntityId,
    [string] $CorrelationId,
    [Parameter(Mandatory)] [string] $OutputRoot,
    [string] $SqlUser,
    [SecureString] $SqlPassword
)

$ErrorActionPreference = 'Stop'
$from = $FromUtc.ToUniversalTime()
$to = $ToUtc.ToUniversalTime()
if ($to -le $from) { throw '-ToUtc must be after -FromUtc.' }

$folder = Join-Path $OutputRoot ("{0}_{1:yyyyMMddTHHmmssZ}" -f $CaseId, (Get-Date).ToUniversalTime())
if (Test-Path $folder) { throw "$folder already exists." }
New-Item -ItemType Directory -Path $folder | Out-Null

$builder = New-Object System.Data.SqlClient.SqlConnectionStringBuilder
$builder['Data Source'] = $Server
$builder['Initial Catalog'] = $Database
$builder['Application Name'] = "SMOG evidence export $CaseId"
$builder['Encrypt'] = $true
$builder['TrustServerCertificate'] = $true   # read-only export; set to $false where the server certificate is trusted
if ($SqlUser) {
    $builder['User ID'] = $SqlUser
    $builder['Password'] = [Runtime.InteropServices.Marshal]::PtrToStringAuto([Runtime.InteropServices.Marshal]::SecureStringToBSTR($SqlPassword))
} else {
    $builder['Integrated Security'] = $true
}
$connection = New-Object System.Data.SqlClient.SqlConnection $builder.ConnectionString
$connection.Open()

function Invoke-Query([string] $sql, [hashtable] $parameters, [switch] $Procedure) {
    $cmd = $connection.CreateCommand()
    $cmd.CommandText = $sql
    $cmd.CommandTimeout = 300
    if ($Procedure) { $cmd.CommandType = [System.Data.CommandType]::StoredProcedure }
    foreach ($k in $parameters.Keys) {
        $value = $parameters[$k]
        if ($null -eq $value) { $value = [DBNull]::Value }
        [void] $cmd.Parameters.AddWithValue($k, $value)
    }
    $table = New-Object System.Data.DataTable
    $reader = $cmd.ExecuteReader()
    $table.Load($reader)
    $reader.Close()
    , $table
}

function ConvertTo-Rows([System.Data.DataTable] $table) {
    foreach ($row in $table.Rows) {
        $o = [ordered]@{}
        foreach ($col in $table.Columns) {
            $v = $row[$col.ColumnName]
            if ($v -is [DBNull]) { $v = $null }
            elseif ($v -is [DateTime]) { $v = $v.ToString('yyyy-MM-ddTHH:mm:ss.fff') + 'Z' }  # every stored time is UTC
            elseif ($v -is [byte[]]) { $v = [Convert]::ToBase64String($v) }
            elseif ($v -is [Guid]) { $v = $v.ToString() }
            $o[$col.ColumnName] = $v
        }
        [pscustomobject] $o
    }
}

$scope = @{
    from = $from; to = $to
    userName = if ($UserName) { $UserName } else { $null }
    appUserId = if ($PSBoundParameters.ContainsKey('AppUserId')) { $AppUserId } else { $null }
    entityType = if ($EntityType) { $EntityType } else { $null }
    entityId = if ($PSBoundParameters.ContainsKey('EntityId')) { [string] $EntityId } else { $null }
    correlationId = if ($CorrelationId) { $CorrelationId } else { $null }
}
$p = @{
    '@from' = $from; '@to' = $to; '@userName' = $scope.userName; '@appUserId' = $scope.appUserId
    '@entityType' = $scope.entityType; '@entityId' = $scope.entityId; '@correlationId' = $scope.correlationId
}

# Each filter given narrows the scope; none given = everything in the window. Service events (heartbeats, gaps, writer
# start and stop, alert-job runs) are always included, because they show whether the window is complete.
$queries = [ordered]@{
    user_activity  = @"
SELECT a.* FROM logs.userActivity AS a
 WHERE a.occurredUtc >= @from AND a.occurredUtc < @to
   AND (a.actorType = 'SERVICE'
        OR (    (@userName IS NULL OR a.userName = @userName)
            AND (@appUserId IS NULL OR a.appUserId = @appUserId)
            AND (@entityType IS NULL OR (a.entityType = @entityType AND (@entityId IS NULL OR a.entityKey = @entityId)))
            AND (@correlationId IS NULL OR a.correlationId = @correlationId)))
 ORDER BY a.occurredUtc, a.userActivityId;
"@
    pii_disclosure = @"
SELECT d.*, u.userName FROM logs.piiDisclosure AS d JOIN auth.appUser AS u ON u.appUserId = d.appUserId
 WHERE d.disclosedUtc >= @from AND d.disclosedUtc < @to
   AND (@userName IS NULL OR u.userName = @userName)
   AND (@appUserId IS NULL OR d.appUserId = @appUserId)
   AND (@entityType IS NULL OR (d.entityType = @entityType AND (@entityId IS NULL OR CAST (d.entityId AS NVARCHAR (20)) = @entityId)))
 ORDER BY d.disclosedUtc, d.piiDisclosureId;
"@
    workflow_event = @"
SELECT w.* FROM dbo.workflowEvent AS w
 LEFT JOIN auth.appUser AS u ON u.appUserId = w.actorAppUserId
 WHERE w.occurredUtc >= @from AND w.occurredUtc < @to
   AND (@userName IS NULL OR u.userName = @userName)
   AND (@appUserId IS NULL OR w.actorAppUserId = @appUserId)
   AND (@entityType IS NULL OR (w.entityType = @entityType AND (@entityId IS NULL OR CAST (w.entityId AS NVARCHAR (20)) = @entityId)))
 ORDER BY w.occurredUtc, w.workflowEventId;
"@
    user_session   = @"
SELECT s.userSessionId, CONVERT (CHAR (16), HASHBYTES ('SHA2_256', s.sessionToken), 2) AS sessionRef, s.appUserId, u.userName,
       s.startedUtc, s.endedUtc, s.endReasonCode, s.ipAddress, s.userAgent, s.createdDateUtc, s.modifiedDateUtc, s.isDeleted
  FROM auth.userSession AS s JOIN auth.appUser AS u ON u.appUserId = s.appUserId
 WHERE s.startedUtc < @to AND (s.endedUtc IS NULL OR s.endedUtc >= @from)
   AND (@userName IS NULL OR u.userName = @userName)
   AND (@appUserId IS NULL OR s.appUserId = @appUserId)
 ORDER BY s.startedUtc;
"@
    execution_log  = @"
SELECT e.* FROM logs.ExecutionLog AS e
 WHERE e.StartDateUtc >= @from AND e.StartDateUtc < @to
 ORDER BY e.StartDateUtc, e.ExecutionLogId;
"@
}

$files = @()
foreach ($name in $queries.Keys) {
    $rows = @(ConvertTo-Rows (Invoke-Query $queries[$name] $p))
    $path = Join-Path $folder "$name.json"
    [IO.File]::WriteAllText($path, (ConvertTo-Json -InputObject $rows -Depth 4), (New-Object System.Text.UTF8Encoding $false))
    $files += [ordered]@{ file = "$name.json"; rows = $rows.Count; sha256 = (Get-FileHash $path -Algorithm SHA256).Hash; query = $queries[$name].Trim() }
}

$health = @(ConvertTo-Rows (Invoke-Query 'logs.uspGetAuditHealth' @{ '@sinceUtc' = $from } -Procedure))
$path = Join-Path $folder 'audit_health.json'
[IO.File]::WriteAllText($path, (ConvertTo-Json -InputObject $health -Depth 4), (New-Object System.Text.UTF8Encoding $false))
$files += [ordered]@{ file = 'audit_health.json'; rows = $health.Count; sha256 = (Get-FileHash $path -Algorithm SHA256).Hash; query = 'EXEC logs.uspGetAuditHealth @sinceUtc = @from' }

$clock = (Invoke-Query "SELECT SYSUTCDATETIME () AS dbUtc, @@SERVERNAME AS serverName, DB_NAME () AS databaseName, ORIGINAL_LOGIN () AS login, CAST (SERVERPROPERTY ('ProductVersion') AS NVARCHAR (50)) AS version;" @{}).Rows[0]
$localUtc = (Get-Date).ToUniversalTime()
$connection.Close()

$manifest = [ordered]@{
    caseId              = $CaseId
    exportedUtc         = $localUtc.ToString('o')
    exportedBy          = [Security.Principal.WindowsIdentity]::GetCurrent().Name
    exportedOn          = $env:COMPUTERNAME
    sqlLogin            = $clock.login
    source              = [ordered]@{ server = $clock.serverName; database = $clock.databaseName; version = $clock.version }
    databaseClockUtc    = ([DateTime] $clock.dbUtc).ToString('yyyy-MM-ddTHH:mm:ss.fff') + 'Z'
    clockOffsetMs       = [int] (([DateTime] $clock.dbUtc) - $localUtc).TotalMilliseconds
    timeBasis           = 'All timestamps are UTC as stored. occurredUtc is the application server clock; createdDateUtc is the database server clock (ingestion time).'
    scope               = $scope
    files               = $files
    containsSsn         = $false
    note                = 'Originals remain in the source database. Verify each file against its sha256 before use.'
}
$manifestPath = Join-Path $folder 'manifest.json'
[IO.File]::WriteAllText($manifestPath, (ConvertTo-Json -InputObject $manifest -Depth 5), (New-Object System.Text.UTF8Encoding $false))
$manifestHash = (Get-FileHash $manifestPath -Algorithm SHA256).Hash

$log = Join-Path $folder 'handling-log.txt'
@(
    'Chain of custody. Append one line per action: UTC time | person | action | location | manifest SHA-256 checked (yes/no).',
    ("{0:o} | {1} | exported from {2}/{3} | {4} | manifest sha256 {5}" -f $localUtc, $manifest.exportedBy, $clock.serverName, $clock.databaseName, $folder, $manifestHash)
) | Set-Content -Path $log -Encoding UTF8

Get-ChildItem $folder -File | Where-Object Name -ne 'handling-log.txt' | ForEach-Object { $_.IsReadOnly = $true }

Write-Host "Exported case $CaseId to $folder"
$files | ForEach-Object { Write-Host ("  {0,-22} {1,6} row(s)  {2}" -f $_.file, $_.rows, $_.sha256) }
Write-Host "  manifest.json sha256 $manifestHash (recorded in handling-log.txt)"

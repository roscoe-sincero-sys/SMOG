<#
.SYNOPSIS
    Creates (if needed) and deploys the SMOG database: foundation, tables, views, security, procedures, reference data.

.DESCRIPTION
    Runs every script under this folder in name order with sqlcmd -I -C -b, passing -v DbName=<database> to each (the
    foundation installers assert it against DB_NAME()). Every script is re-runnable, so deploying an existing database
    brings it up to date without dropping data.

    Order:
      00_foundation   util.uspSetObjectDescription, roles and schemas, DDL change logging, execution logging,
                      schema permissions (scripts from .claude/skills/ponytail-sql-objects)
      20_tables       tables, audit triggers, descriptions
      30_views        soft-delete views
      40_security     auth.udfActorCan and row-level security
      50_procedures   stored procedures (each grants its own EXECUTE)
      60_referenceData roles, counties, workflow steps
      90_appLogin     optional application login (-AppLogin)
      95_serverAudit  optional SQL Server Audit (-ServerAuditPath): direct table access, permission and audit changes,
                      backups. Needs ALTER ANY SERVER AUDIT and a folder the SQL Server service account can write.

.EXAMPLE
    .\deploy.ps1 -Server '.\PORTAL' -Database SMOG -AppLogin smog_app -AppPassword (Read-Host -AsSecureString)

.EXAMPLE
    .\deploy.ps1 -Server 'sql01' -Database SMOG -SqlUser deployer -SqlPassword $pw

.EXAMPLE
    .\deploy.ps1 -Server 'sql01' -Database SMOG -ServerAuditPath 'D:\SqlAudit'
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string] $Server,
    [string] $Database = 'SMOG',
    [string] $SqlUser,
    [SecureString] $SqlPassword,
    [string] $AppLogin,
    [SecureString] $AppPassword,
    [switch] $SkipCreateDatabase,
    [string] $ServerAuditPath
)

$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot

function ConvertTo-PlainText([SecureString] $s) {
    if (-not $s) { return $null }
    [Runtime.InteropServices.Marshal]::PtrToStringAuto([Runtime.InteropServices.Marshal]::SecureStringToBSTR($s))
}

[string[]] $auth = if ($SqlUser) { @('-U', $SqlUser, '-P', (ConvertTo-PlainText $SqlPassword)) } else { @('-E') }

function Invoke-Sqlcmd2([string] $db, [string[]] $extra, [switch] $Show) {
    $out = & sqlcmd -S $Server -d $db @auth -I -C -b @extra
    if ($LASTEXITCODE -ne 0) {
        $out | ForEach-Object { Write-Host $_ }
        throw "sqlcmd failed (exit $LASTEXITCODE): $($extra -join ' ')"
    }
    if ($Show) { $out | ForEach-Object { Write-Host $_ } }
}

if (-not $SkipCreateDatabase) {
    Write-Host "Ensuring database [$Database] exists on $Server ..."
    Invoke-Sqlcmd2 'master' @('-Q', "IF DB_ID(N'$Database') IS NULL CREATE DATABASE [$Database];")
}

$folders = '00_foundation', '20_tables', '30_views', '40_security', '50_procedures', '60_referenceData'
foreach ($folder in $folders) {
    Get-ChildItem -Path (Join-Path $root $folder) -Filter *.sql | Sort-Object Name | ForEach-Object {
        Write-Host "  $folder/$($_.Name)"
        Invoke-Sqlcmd2 $Database @('-v', "DbName=$Database", '-i', $_.FullName)
    }
}

if ($AppLogin) {
    if (-not $AppPassword) { throw '-AppPassword is required with -AppLogin.' }
    Write-Host "Ensuring application login [$AppLogin] ..."
    $plain = ConvertTo-PlainText $AppPassword
    Invoke-Sqlcmd2 $Database @('-v', "AppLogin=$AppLogin", "AppPassword=$plain", '-i', (Join-Path $root '90_appLogin\9010_appLogin.sql'))
}

if ($ServerAuditPath) {
    Write-Host "Ensuring SQL Server Audit (files in $ServerAuditPath) ..."
    # Passed as an environment variable, which sqlcmd reads as a scripting variable: a -v value cannot hold spaces.
    $env:AuditPath = $ServerAuditPath.TrimEnd('\') + '\'
    $env:AppLogin = if ($AppLogin) { $AppLogin } else { 'smog_app' }   # filtered out of the audit except for its logins
    try { Invoke-Sqlcmd2 $Database @('-v', "DbName=$Database", '-i', (Join-Path $root '95_serverAudit\9510_sqlServerAudit.sql')) -Show }
    finally { Remove-Item Env:AuditPath, Env:AppLogin -ErrorAction SilentlyContinue }
}

Write-Host "Verifying the DDL audit trail ..."
Invoke-Sqlcmd2 $Database @('-Q', 'EXEC logs.uspDdlAuditVerify;') -Show

Write-Host "Deployed [$Database] on $Server."
Write-Host 'Current signature for the DatabaseSignature application setting'
Invoke-Sqlcmd2 $Database @('-h', '-1', '-W', '-Q', 'SET NOCOUNT ON; EXEC util.uspGetDatabaseSignature;') -Show

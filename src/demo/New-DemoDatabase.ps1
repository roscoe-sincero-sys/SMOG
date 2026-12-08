<#
.SYNOPSIS
    Builds the SMOG demonstration database: a fresh database, the eight demo accounts, and a realistic registry of 500
    licenses with their permits, bonds, annual reports, fees, blast records and notices of violation.

.DESCRIPTION
    1. Creates the database (refuses if it exists, unless -Recreate, which drops it first).
    2. Deploys every SMOG object into it with ..\database\deploy.ps1.
    3. Runs Smog.DemoSeed, which creates the accounts and roles and loads the records.
    4. Prints the passwords file and how to point SMOG at the database.

    See README.md in this folder for what gets created, in plain words. Development and demo use only: never run it
    against a database that holds real records.

.EXAMPLE
    .\New-DemoDatabase.ps1 -Server '.\PORTAL'

.EXAMPLE
    .\New-DemoDatabase.ps1 -Server '.\PORTAL' -Database SMOG_Demo -Recreate
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string] $Server,
    [string] $Database = 'SMOG_Demo',
    [switch] $Recreate,
    [string] $AppLogin = 'smog_app',
    [SecureString] $AppPassword,
    [int] $Seed = 20261207
)

$ErrorActionPreference = 'Stop'
$here = $PSScriptRoot
$src = Split-Path $here -Parent

if ($Database -notmatch '^[A-Za-z0-9_]+$') { throw 'Use a database name of letters, digits and underscores.' }

function Invoke-Query([string] $db, [string] $sql) {
    $out = & sqlcmd -S $Server -d $db -E -I -C -b -h -1 -W -Q "SET NOCOUNT ON; $sql"
    if ($LASTEXITCODE -ne 0) { $out | ForEach-Object { Write-Host $_ }; throw "sqlcmd failed: $sql" }
    ($out | Where-Object { $_ -ne '' }) -join "`n"
}

# 1. A fresh, empty database.
$exists = (Invoke-Query 'master' "SELECT CASE WHEN DB_ID (N'$Database') IS NULL THEN 0 ELSE 1 END;").Trim() -eq '1'
if ($exists) {
    if (-not $Recreate) { throw "Database [$Database] already exists. Add -Recreate to drop it and build it again." }
    Write-Host "Dropping [$Database] ..."
    Invoke-Query 'master' "ALTER DATABASE [$Database] SET SINGLE_USER WITH ROLLBACK IMMEDIATE; DROP DATABASE [$Database];" | Out-Null
}

# The application login is shared by every SMOG database on the server; its password only matters when it is created.
$loginExists = (Invoke-Query 'master' "SELECT CASE WHEN SUSER_ID (N'$AppLogin') IS NULL THEN 0 ELSE 1 END;").Trim() -eq '1'
if (-not $loginExists -and -not $AppPassword) { throw "Login [$AppLogin] does not exist yet. Add -AppPassword (Read-Host -AsSecureString) to create it." }
if ($loginExists) {
    $AppPassword = ConvertTo-SecureString ([guid]::NewGuid().ToString('N') + 'Aa1!') -AsPlainText -Force   # ignored: the login exists
}

# 2. Every SMOG object, reference data and the built-in roles.
Write-Host "Deploying SMOG into [$Database] ..."
& (Join-Path $src 'database\deploy.ps1') -Server $Server -Database $Database -AppLogin $AppLogin -AppPassword $AppPassword | Out-Null

# 3. Accounts, roles and records.
Write-Host "Seeding the demo ..."
& dotnet run --project (Join-Path $here 'Smog.DemoSeed') -- --server $Server --database $Database --seed $Seed | Out-Host
if ($LASTEXITCODE -ne 0) { throw "The demo seed failed." }
$signature = (Invoke-Query $Database 'EXEC util.uspGetDatabaseSignature;').Trim()

# 4. How to use it.
Write-Host ""
Write-Host "Done. To run SMOG against [$Database], point its connection string at it (from src\Smog.Web):"
Write-Host "  dotnet user-secrets set ConnectionStrings:Smog `"Server=$Server;Database=$Database;User ID=$AppLogin;Password=<the $AppLogin password>;TrustServerCertificate=true;Application Name=SMOG Web`""
Write-Host "To stop the 'database changed' warning, set `"DatabaseSignature`": `"$signature`" in src\Smog.Web\appsettings.json."
Write-Host "Then: dotnet run --launch-profile http, and sign in with an account from App_Data\Demo-sign-ins.json."

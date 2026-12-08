# Passwords and keys on the UAT and PROD servers

This guide is for the people who install SMOG on the **UAT** (user acceptance testing) and **PROD** (production)
servers. It explains every password and secret key SMOG needs, where each one goes, and how to change it later.

It follows on from [user-secrets.md](user-secrets.md), which covers a developer's own computer.

> **The password in this guide is made up.** It is the same one used in [user-secrets.md](user-secrets.md),
> `Example-Only-Pa55word!`, so you can follow the same password from development to UAT to PROD. Wherever you see
> it, put in **that environment's own password**. The guide marks each spot with **UAT** or **PROD** so you know
> which one goes there. Never type a real password into this document or any other file in the project.

## The big picture

Each environment has its **own** SMOG database password. They must all be different.

| Environment | Where the SMOG database password is kept | Example in the guides | What you put there |
|---|---|---|---|
| Development | User secrets on the developer's own computer | `Example-Only-Pa55word!` | The developer's own test password |
| **UAT** | 1. the `smog_app` login on the UAT SQL Server<br>2. an environment variable on the UAT web server | `Example-Only-Pa55word!` | **The UAT password.** It must be the same in both places. |
| **PROD** | 1. the `smog_app` login on the PROD SQL Server<br>2. an environment variable on the PROD web server | `Example-Only-Pa55word!` | **The PROD password.** Same in both places, different from UAT. |

The most important idea in this guide:

> **On a server, the database password lives in two places, and they must match.** SQL Server holds the password of
> the `smog_app` login. The web server holds a copy inside the connection string, so SMOG can sign in. If you change
> one, you must change the other.

```
   UAT SQL Server                         UAT web server (IIS)
 ┌──────────────────────────┐          ┌─────────────────────────────────────────────────────────┐
 │ login: smog_app          │  ◄────── │ ConnectionStrings__Smog =                               │
 │ password: <UAT password> │  signs in│   "...User ID=smog_app;Password=<UAT password>;..."     │
 └──────────────────────────┘          └─────────────────────────────────────────────────────────┘
   PROD works the same way, with the PROD password, on the PROD servers.
```

## Every secret SMOG uses on a server

| Setting (environment variable) | What it is | Example in this guide | Same in UAT and PROD? |
|---|---|---|---|
| `ConnectionStrings__Smog` | How SMOG reaches the database, **including the `smog_app` password** | `...Password=Example-Only-Pa55word!...` | **No.** Different server, different password. |
| `Security__OtpHmacKey` | A secret key that protects the six-character sign-in codes | `<generated key>` | **No.** Generate one for each environment. |
| `Security__PiiEncryptionKey` | The key that encrypts Social Security numbers in the database | `<generated key>` | **No.** Generate one for each environment. **Losing it makes every stored SSN unreadable.** |
| `Smtp__Password` (and `Smtp__UserName`, `Smtp__Host`) | The mail account that sends sign-in codes and security alerts | `Example-Only-Mail-Pa55!` | Usually not. Ask the mail team. |

There is also one password that is used only while installing, not by the running application:

| Used by | What it is | Notes |
|---|---|---|
| `deploy.ps1 -AppPassword` | Sets the `smog_app` password the **first** time the login is created | Must be the same password you then put in `ConnectionStrings__Smog`. |

And an optional one: if you set up outside monitoring of the audit trail (see `src/SECURITY-REVIEW.md`, action 12),
its SQL login (for example `smog_monitor`) has its own password, also different for UAT and PROD.

## Where secrets must never go

- **Not** in `appsettings.json` or any other `appsettings.*.json` file.
- **Not** in `web.config` in the site folder. That folder is copied, zipped and backed up with the application files.
- **Not** in scripts, tickets, e-mails, chat messages or this documentation.
- **Not** copied from UAT to PROD or from PROD to UAT. Each environment gets its own.

SMOG reads its secrets from **environment variables** set on the IIS application pool. Those are stored in IIS's own
configuration (`applicationHost.config`), outside the site folder, readable only by server administrators.

> SMOG does not read from a key vault today. If MDE wants one (Azure Key Vault or similar), a developer has to add it
> to `src/Smog.Web/Program.cs` first. The setting names in this guide stay the same.

---

## Part 1: Install on UAT

The example names below are made up. Use your own:

| Example in this guide | Meaning |
|---|---|
| `uat-sql01` | the UAT SQL Server |
| `SMOG` | the database name |
| `SMOG` | the IIS application pool that runs the SMOG site |

### Step 1. Create the database and the `smog_app` login (on any machine with `sqlcmd`)

Run this as a person who is allowed to create databases and logins on the UAT SQL Server:

```powershell
cd src\database
.\deploy.ps1 -Server 'uat-sql01' -Database SMOG -AppLogin smog_app -AppPassword (Read-Host 'UAT smog_app password' -AsSecureString)
```

When it asks, type **the UAT password**. In this guide's example that is `Example-Only-Pa55word!`, but use the real
UAT password. Nothing is shown on screen while you type, and the password is not saved in your PowerShell history.

Write the UAT password into MDE's password manager now (for example under "SMOG UAT – smog_app"). You will need it in
step 3.

> `deploy.ps1` sets the password **only when it creates the login**. Running it again later does not change the
> password. To change it, see [Changing a password later](#changing-a-password-later).

### Step 2. Generate the two secret keys for UAT

Run this on any Windows machine. It prints a new random key each time:

```powershell
function New-SmogKey {
    $bytes = New-Object byte[] 32
    $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    $rng.GetBytes($bytes); $rng.Dispose()
    [Convert]::ToBase64String($bytes)
}
"Security__OtpHmacKey       = $(New-SmogKey)"
"Security__PiiEncryptionKey = $(New-SmogKey)"
```

Save both values in the password manager ("SMOG UAT – OtpHmacKey", "SMOG UAT – PiiEncryptionKey").

**Back up the UAT `PiiEncryptionKey` somewhere safe.** If it is lost, the SSNs in the UAT database can never be read
again.

### Step 3. Put the secrets on the UAT web server

Run PowerShell **as Administrator** on the UAT web server. This small helper adds or replaces one environment
variable on the SMOG application pool:

```powershell
Import-Module WebAdministration

function Set-SmogSetting([string] $Name, [string] $Value, [string] $AppPool = 'SMOG') {
    $filter = "system.applicationHost/applicationPools/add[@name='$AppPool']/environmentVariables"
    Remove-WebConfigurationProperty -PSPath 'MACHINE/WEBROOT/APPHOST' -Filter $filter -Name '.' -AtElement @{ name = $Name } -ErrorAction SilentlyContinue
    Add-WebConfigurationProperty    -PSPath 'MACHINE/WEBROOT/APPHOST' -Filter $filter -Name '.' -Value @{ name = $Name; value = $Value }
}
```

Now set the UAT values:

```powershell
# Which environment this is. UAT runs as "Staging"; it behaves like production (no demo accounts, no codes in the log).
Set-SmogSetting 'ASPNETCORE_ENVIRONMENT'      'Staging'
Set-SmogSetting 'Branding__EnvironmentLabel'  'UAT'

# The database. The password here must match the one you typed in step 1.      <-- UAT password goes here
Set-SmogSetting 'ConnectionStrings__Smog' 'Server=uat-sql01;Database=SMOG;User ID=smog_app;Password=Example-Only-Pa55word!;Encrypt=True'

# The keys from step 2.                                                         <-- UAT keys go here
Set-SmogSetting 'Security__OtpHmacKey'       '<UAT OtpHmacKey from step 2>'
Set-SmogSetting 'Security__PiiEncryptionKey' '<UAT PiiEncryptionKey from step 2>'

# The mail account for sign-in codes (values from the mail team).               <-- UAT mail password goes here
Set-SmogSetting 'Smtp__Host'     'smtp.example.org'
Set-SmogSetting 'Smtp__From'     'smog-uat@example.org'
Set-SmogSetting 'Smtp__UserName' 'smog-uat@example.org'
Set-SmogSetting 'Smtp__Password' 'Example-Only-Mail-Pa55!'
```

What changed compared with a developer's computer:

| | Development ([user-secrets.md](user-secrets.md)) | UAT |
|---|---|---|
| Where the setting lives | user secrets | IIS application pool environment variable |
| Setting name | `ConnectionStrings:Smog` (colon) | `ConnectionStrings__Smog` (two underscores) |
| Server | `.\PORTAL` (this computer) | `uat-sql01` |
| Password | the developer's own | **the UAT password** |
| Certificate | `TrustServerCertificate=true` | `Encrypt=True`, and **no** `TrustServerCertificate`. The UAT SQL Server needs a certificate the web server trusts. |

#### Typing the real values safely

The commands above show the example values so the steps are easy to follow. **With the real values, do not type them
into the command itself.** PowerShell remembers every command you run (press the up arrow to see), so a password
typed into a command stays on the server.

Instead, let PowerShell **ask** you for each value. What you type is hidden, and it never becomes part of a command.

**1. Add one more helper** (in the same Administrator PowerShell window as `Set-SmogSetting`):

```powershell
# Asks for a value without showing it on screen, and hands it straight to the next command.
function Read-Secret([string] $Question) {
    $hidden = Read-Host $Question -AsSecureString
    [Runtime.InteropServices.Marshal]::PtrToStringAuto([Runtime.InteropServices.Marshal]::SecureStringToBSTR($hidden))
}
```

**2. Set each secret.** Run these one at a time. Each one asks a question; paste or type the answer from the
password manager and press Enter.

```powershell
# The database password (the same one you typed in step 1).                     <-- UAT password
$dbPassword = Read-Secret 'UAT smog_app password'
Set-SmogSetting 'ConnectionStrings__Smog' "Server=uat-sql01;Database=SMOG;User ID=smog_app;Password=$dbPassword;Encrypt=True"
Remove-Variable dbPassword

# The two keys from step 2.                                                     <-- UAT keys
Set-SmogSetting 'Security__OtpHmacKey'       (Read-Secret 'UAT OtpHmacKey')
Set-SmogSetting 'Security__PiiEncryptionKey' (Read-Secret 'UAT PiiEncryptionKey')

# The mail password from the mail team.                                         <-- UAT mail password
Set-SmogSetting 'Smtp__Password' (Read-Secret 'UAT mail password')
```

What you will see:

```
UAT smog_app password: *********************
UAT OtpHmacKey: ********************************************
UAT PiiEncryptionKey: ********************************************
UAT mail password: ***********************
```

Why the database password looks different from the other three: it is only **part** of a longer setting (the
connection string), so it is held for a moment in `$dbPassword` while the full setting is put together, then removed.
The keys and the mail password are whole settings on their own, so the answer goes straight in.

**3. Check that all four were set**, without showing their values:

```powershell
Get-WebConfigurationProperty -PSPath 'MACHINE/WEBROOT/APPHOST' -Name 'name' `
    -Filter "system.applicationHost/applicationPools/add[@name='SMOG']/environmentVariables/add" |
    Select-Object -ExpandProperty Value
```

The list should include `ConnectionStrings__Smog`, `Security__OtpHmacKey`, `Security__PiiEncryptionKey` and
`Smtp__Password`. If you typed something wrong, run that one line from step 2 again: `Set-SmogSetting` replaces the
old value.

For **PROD**, it is the same three steps on the PROD web server, with `prod-sql01` in the connection string, the word
`PROD` in the questions, and the PROD values from the password manager.

> **Passwords with special characters.** If a password contains a semicolon (`;`) or a single quote (`'`), it can
> break the connection string. The simplest fix is to choose a password without those two characters.

The rest of the UAT settings (alert recipients, `AllowedHosts`, proxy address, spool folder, data-protection key
folder) are not passwords. They are listed in `src/README.md` under "Production configuration".

### Step 4. Restart the site and check it

```powershell
Restart-WebAppPool -Name 'SMOG'
```

Then open the UAT site:

| What you see | Meaning |
|---|---|
| The sign-in page loads, and "UAT" shows in the page banner | The settings were read. |
| The site does not start, and the Windows event log says `Security:OtpHmacKey is not configured` or `Security:PiiEncryptionKey is not configured` | A key is missing or misspelled (step 3). |
| `PiiEncryptionKey must be exactly 32 bytes` | The key was copied incompletely. Copy the whole value from step 2. |
| An error page after signing in, and the event log shows `Login failed for user 'smog_app'` | The password on the web server does not match the one in SQL Server. Compare step 1 and step 3. |
| A certificate error in the event log | The UAT SQL Server's certificate is not trusted by the web server. Fix the certificate; do **not** add `TrustServerCertificate=true`. |

---

## Part 2: Install on PROD

PROD is done exactly like UAT, with **new values for everything**. Do not reuse any UAT value.

| Step | UAT | **PROD** |
|---|---|---|
| 1. Create the login | `deploy.ps1 -Server 'uat-sql01' ...` and type the **UAT** password | `deploy.ps1 -Server 'prod-sql01' ...` and type the **PROD** password |
| 2. Generate keys | Run `New-SmogKey` twice, save as "SMOG UAT – ..." | Run `New-SmogKey` twice **again**, save as "SMOG PROD – ..." |
| 3. Environment name | `ASPNETCORE_ENVIRONMENT = Staging`, label `UAT` | `ASPNETCORE_ENVIRONMENT = Production`, label empty (`''`) |
| 3. Connection string | `Server=uat-sql01;...;Password=`**`<UAT password>`**`;Encrypt=True` | `Server=prod-sql01;...;Password=`**`<PROD password>`**`;Encrypt=True` |
| 3. Keys | the UAT keys | the PROD keys |
| 3. Mail | the UAT mail account | the PROD mail account |

The PROD commands, with the same made-up example password so you can compare them line by line with UAT:

```powershell
# On a machine with sqlcmd: type the PROD password when asked.                  <-- PROD password goes here
.\deploy.ps1 -Server 'prod-sql01' -Database SMOG -AppLogin smog_app -AppPassword (Read-Host 'PROD smog_app password' -AsSecureString)

# On the PROD web server, as Administrator, after defining Set-SmogSetting (Part 1, step 3):
Set-SmogSetting 'ASPNETCORE_ENVIRONMENT'      'Production'
Set-SmogSetting 'Branding__EnvironmentLabel'  ''
Set-SmogSetting 'ConnectionStrings__Smog'     'Server=prod-sql01;Database=SMOG;User ID=smog_app;Password=Example-Only-Pa55word!;Encrypt=True'   # <-- PROD password
Set-SmogSetting 'Security__OtpHmacKey'        '<PROD OtpHmacKey>'                                                                    # <-- PROD key
Set-SmogSetting 'Security__PiiEncryptionKey'  '<PROD PiiEncryptionKey>'                                                              # <-- PROD key
Set-SmogSetting 'Smtp__Password'              'Example-Only-Mail-Pa55!'                                                              # <-- PROD mail password
Restart-WebAppPool -Name 'SMOG'
```

These lines show the example values so you can compare them with UAT. **With the real PROD values, use `Read-Secret`
exactly as in [Typing the real values safely](#typing-the-real-values-safely)**, with `PROD` in the questions.

Extra care for PROD:

- **Fewer people.** Only the people who run PROD should be able to read the PROD entries in the password manager and
  sign in to the PROD servers as administrators.
- **Back up the PROD `PiiEncryptionKey`** in at least two safe places that MDE controls. Without it, the PROD SSNs are
  lost for good.
- **More than one web server?** Every PROD web server must have the **same** PROD keys and the same connection
  string, and `DataProtection__KeysPath` must point to one shared folder. Otherwise users are signed out when they move
  between servers, and SSNs saved on one server cannot be read on another.

---

## Changing a password later

Running `deploy.ps1` again does **not** change the `smog_app` password. Change it in both places yourself, in this
order. SMOG cannot reach the database between steps 1 and 3, so do it in a quiet period (it takes a minute).

1. **On the SQL Server** (as an administrator), set the new password:

   ```sql
   ALTER LOGIN smog_app WITH PASSWORD = 'Example-Only-Pa55word!';   -- <-- the NEW UAT or PROD password
   ```

2. **On the web server**, put the same new password into the connection string:

   ```powershell
   Set-SmogSetting 'ConnectionStrings__Smog' 'Server=uat-sql01;Database=SMOG;User ID=smog_app;Password=Example-Only-Pa55word!;Encrypt=True'   # <-- the NEW password
   ```

3. **Restart** the application pool: `Restart-WebAppPool -Name 'SMOG'`.
4. **Check** that you can sign in, and update the password manager.

On a farm with several web servers, do step 2 on every server before step 3.

### Changing the mail password

Set the new `Smtp__Password` on each web server and restart the application pool. Nothing changes in SQL Server.

### Changing the keys: be careful

| Key | Can I just replace it? |
|---|---|
| `Security__OtpHmacKey` | **Yes.** Sign-in codes that are in flight stop working, so anyone halfway through signing in has to start again. Nothing else is lost. |
| `Security__PiiEncryptionKey` | **No.** Every SSN already in the database was encrypted with the old key and could no longer be read. This key cannot be changed until a developer adds support for using an old and a new key side by side. Replace it only if it has leaked, and talk to the development team first. |

## If a password or key leaks

| What leaked | What to do now |
|---|---|
| The `smog_app` password | Change it at once ([Changing a password later](#changing-a-password-later)). Review the SQL Server Audit for use of `smog_app` from unexpected programs or computers (see `src/SECURITY-REVIEW.md`, Part 4). |
| `Security__OtpHmacKey` | Replace it and restart. |
| `Security__PiiEncryptionKey` | Treat it as an incident. Someone with this key **and** a copy of the database could read SSNs. Contact security and the development team. |
| The mail password | Ask the mail team to change it, then update `Smtp__Password`. |

## Checklist for each environment

Tick each line separately for UAT and for PROD.

| | UAT | PROD |
|---|---|---|
| `smog_app` login created with this environment's own password | ☐ | ☐ |
| The same password set in `ConnectionStrings__Smog` on every web server | ☐ | ☐ |
| Connection string uses `Encrypt=True` and has no `TrustServerCertificate` | ☐ | ☐ |
| Two new keys generated for this environment (not copied from another) | ☐ | ☐ |
| `PiiEncryptionKey` backed up in a safe place | ☐ | ☐ |
| Mail settings set | ☐ | ☐ |
| `ASPNETCORE_ENVIRONMENT` set (`Staging` for UAT, `Production` for PROD) | ☐ | ☐ |
| No password or key in any `appsettings*.json` or `web.config` on the server | ☐ | ☐ |
| All values saved in the password manager under this environment's name | ☐ | ☐ |
| Signed in successfully after the restart | ☐ | ☐ |

# Keeping passwords out of the code: user secrets

This guide explains how SMOG gets its database password on a developer's computer without that password ever being
written into the project's files.

> **The password in this guide is made up.** Everywhere you see `Example-Only-Pa55word!`, use your own password
> instead. Never copy a real password into a document, a chat message or a code file.

## The idea in one minute

SMOG needs a password to connect to the database. If you put that password in `appsettings.json`, it gets saved with
the code. Then anyone who can see the code can see the password, and it stays in the project's history forever.

**User secrets** solve this. A user secret is a setting that is saved in a small file in **your own user folder** on
your computer, not in the project folder. When you run SMOG on your computer, it reads that file and uses the password.
The password never goes into the project, so it is never shared by accident.

Think of it like this:

| | Where it lives | Who can see it |
|---|---|---|
| `appsettings.json` | In the project folder | Everyone who has the code |
| User secrets | In your own Windows user folder | Only you, on your computer |

User secrets are **only for developers' own computers**. Servers get their passwords a different way (see
[On a server](#on-a-server-not-user-secrets) below).

## Before you start

You need:

- the .NET 9 SDK (the `dotnet` command)
- a SQL Server login that SMOG can use, and its password (for example `smog_app`, created by `src/database/deploy.ps1`)

SMOG is already set up for user secrets. Its project file (`src/Smog.Web/Smog.Web.csproj`) contains a line like this:

```xml
<UserSecretsId>smog-web-6f3c1c2e-8f4b-4d0e-9a52-2d6c0b8b7a11</UserSecretsId>
```

That ID is just a name for SMOG's secrets folder. It is not secret itself. You do **not** need to run
`dotnet user-secrets init`; that step only adds this line, and it is already there.

## Step 1: Open a terminal in the web project folder

```powershell
cd src\Smog.Web
```

Every `dotnet user-secrets` command must be run from this folder (the one with `Smog.Web.csproj` in it).

## Step 2: Save the database connection

SMOG looks for a setting called `ConnectionStrings:Smog`. Save it as a user secret:

```powershell
dotnet user-secrets set "ConnectionStrings:Smog" "Server=.\PORTAL;Database=SMOG;User ID=smog_app;Password=Example-Only-Pa55word!;TrustServerCertificate=true"
```

What each part means:

| Part | Meaning |
|---|---|
| `Server=.\PORTAL` | Which SQL Server to use. `.` means "this computer"; `PORTAL` is the instance name. Use your own. |
| `Database=SMOG` | Which database. |
| `User ID=smog_app` | The SQL login SMOG signs in with. |
| `Password=Example-Only-Pa55word!` | That login's password. **Put your real password here, not this one.** |
| `TrustServerCertificate=true` | Accept the computer's own test certificate. Fine on your own computer, **never on a server**. |

You should see:

```
Successfully saved ConnectionStrings:Smog to the secret store.
```

> **Tip for PowerShell:** keep the whole connection string inside double quotes, as shown. If your password contains a
> `$` or a backtick (`` ` ``), use single quotes around the connection string instead, so PowerShell does not change
> those characters.

## Step 3: Check that it was saved

```powershell
dotnet user-secrets list
```

This prints every secret SMOG has on your computer:

```
ConnectionStrings:Smog = Server=.\PORTAL;Database=SMOG;User ID=smog_app;Password=Example-Only-Pa55word!;TrustServerCertificate=true
```

Note that this shows the password on your screen. Do not run it while sharing your screen, and do not paste its output
anywhere.

## Step 4: Run SMOG

```powershell
dotnet run --launch-profile http
```

SMOG starts and connects with the password from your user secrets. You did not have to write the password into any
project file.

## How SMOG finds the password

When SMOG starts on a developer's computer (the "Development" environment), it collects its settings from several
places, in this order. **A later place wins over an earlier one:**

1. `appsettings.json`: shared settings, no passwords
2. `appsettings.Development.json`: development defaults
3. **user secrets**: your own passwords
4. environment variables
5. command-line arguments

So your user secret for `ConnectionStrings:Smog` replaces the fallback in `appsettings.Development.json` (which signs in
with your Windows account and has no password), without you editing that file.

User secrets are only read in the Development environment. If SMOG runs as Production, it ignores them on purpose.

## Where the secret is actually stored

On Windows, the secrets are in a plain JSON file in your user profile:

```
%APPDATA%\Microsoft\UserSecrets\smog-web-6f3c1c2e-8f4b-4d0e-9a52-2d6c0b8b7a11\secrets.json
```

It looks like this:

```json
{
  "ConnectionStrings:Smog": "Server=.\\PORTAL;Database=SMOG;User ID=smog_app;Password=Example-Only-Pa55word!;TrustServerCertificate=true"
}
```

Two things to know:

- **It is outside the project folder**, so it is never saved with the code or pushed to GitHub.
- **It is not encrypted.** It is protected only by your Windows account. That is fine for a test database on your own
  computer, and is why user secrets are never used for real production passwords.

## Other things you can do

| I want to... | Command (run in `src\Smog.Web`) |
|---|---|
| Change the password | Run the same `set` command again with the new value. It replaces the old one. |
| See all my secrets | `dotnet user-secrets list` |
| Delete one secret | `dotnet user-secrets remove "ConnectionStrings:Smog"` |
| Delete all of SMOG's secrets | `dotnet user-secrets clear` |

## Other settings you might keep as user secrets

Any setting can be a user secret. Use the same name that appears in `appsettings.json`, with a colon (`:`) between the
levels. For example, to try SMOG's e-mail sending with your own test mail account:

```powershell
dotnet user-secrets set "Smtp:Host" "smtp.example.org"
dotnet user-secrets set "Smtp:UserName" "test-sender@example.org"
dotnet user-secrets set "Smtp:Password" "Example-Only-Mail-Pa55!"
```

(These values are made up too.)

## On a server (not user secrets)

User secrets are for developers only. On a test or production server, SMOG reads its passwords from **environment
variables** or a **key vault**. The setting names are the same, but the colon becomes **two underscores** (`__`):

```powershell
# Example only: set by the server administrator, never typed into a code file.
$env:ConnectionStrings__Smog = "Server=sql01;Database=SMOG;User ID=smog_app;Password=Example-Only-Pa55word!;Encrypt=True"
```

On a server, the connection string must use `Encrypt=True` with a trusted certificate, and must **not** contain
`TrustServerCertificate=true`.

The step-by-step guide for the servers, using the same example password so you can follow it from here, is
[server-passwords.md](server-passwords.md). The other production settings are listed in `src/README.md` under
"Production configuration".

## Common problems

| What you see | What to do |
|---|---|
| `Could not find a MSBuild project file` | You are in the wrong folder. Run `cd src\Smog.Web` first, or add `--project src\Smog.Web` to the command. |
| SMOG connects with your Windows account instead of `smog_app` | Your secret is missing or its name is misspelled, so SMOG used the fallback in `appsettings.Development.json`. Run `dotnet user-secrets list` and check that the name is exactly `ConnectionStrings:Smog`. |
| `Login failed for user 'smog_app'` | The password in your secret does not match the SQL login's password. Set it again with the right one. |
| The secret is ignored | SMOG is not running as Development. Use `dotnet run --launch-profile http`, which sets `ASPNETCORE_ENVIRONMENT=Development`. |
| A server connection fails with a certificate error | You copied `TrustServerCertificate=true` to a server. Remove it and install a trusted certificate on SQL Server. |

## The rules, short version

1. **Never** put a real password in `appsettings.json`, `appsettings.Development.json`, a script, or a document.
2. On your own computer, use `dotnet user-secrets set`.
3. On a server, use environment variables or a key vault.
4. If a real password is ever saved in a project file by mistake, treat it as leaked: change the password on SQL
   Server, then remove it from the file.

Microsoft's full guide: [Safe storage of app secrets in development in ASP.NET Core](https://learn.microsoft.com/aspnet/core/security/app-secrets).

# SMOG: Gas, Oil & Surface Mining Licensure & Permit System

An ASP.NET Core 9 MVC application on SQL Server 2022, built from `requirements/requirements.txt` and the wireframe in
`requirements/`.

```
src/
├── Smog.sln
├── database/            SQL Server 2022 scripts + deploy.ps1
├── Smog.Web/            ASP.NET Core 9 MVC (Razor + htmx), Dapper, stored procedures
│   └── ClientApp/       Angular 22 client: the data-heavy grids
├── Smog.Tests/          xUnit tests for the security and audit primitives
└── tools/               Export-AuditEvidence.ps1: scoped, hashed copy of the audit evidence for an incident
```

The security review against the four checklists in `requirements/` (three on web vulnerabilities, one on security
logging) is in [SECURITY-REVIEW.md](SECURITY-REVIEW.md), with its findings, fixes, tests and the actions left for
deployment.

## Requirements traceability

| # | Requirement | How it is met |
|---|---|---|
| 1 | ASP.NET Core 9 MVC; Angular for data-heavy screens; htmx + Razor where that takes less code | MVC controllers and Razor views throughout. The four data-heavy lists (permits, licenses, bonds, audit log) are Angular grid islands, each bootstrapped inside its Razor page (`ClientApp/src/main.ts`) and fed by `/api/*`. Detail pages, tabs, workflow actions, inline forms, live search, filters and SSN reveal use htmx. |
| 2 | USWDS styling, WCAG 2.2 AA | USWDS 3 (served locally) with an MDE-green theme in `wwwroot/css/site.css`. The follow-up accessibility review found zero axe-core violations across 108 rendered states on 2026-12-05. WAVE report totals remain unverified. See `SECURITY-REVIEW.md`. The side menu collapses to icons and back (remembered per browser), and each module has a description pop-up on hover and focus that Escape dismisses (1.4.13). The app has a skip link, landmarks, labelled fields with `aria-describedby` errors, a USWDS step indicator with `aria-current="step"`, sortable headers with `aria-sort`, live regions for htmx updates and grid results, focus moved after swaps, ≥ 24 px targets, reflow at 320 px, a session-timeout warning (2.2.1), and paste-friendly OTP and password fields with no cognitive test (3.3.8). The map has a table alternative. |
| 3 | SQL Server 2022 | Scripts use 2022 features (`LEAST`, `IS DISTINCT FROM`, `ISJSON(…, ARRAY)`) and nothing from 2025; checked by `.claude/hooks/validate-sql.py`. |
| 4 | Stored procedures, Dapper | All data access goes through 53 stored procedures called with Dapper (`Data/Repositories.cs`). The application role holds only `EXECUTE` on procedures plus `SELECT/INSERT/UPDATE` on `dbo`, and nothing on `auth`. |
| 5 | Row-level security | `auth.rowAccessPolicy` (`database/40_security/4020_rowLevelSecurity.sql`) applies filter and block predicates to permits and their bonds, violations, reports, blast records and receipts, and to licenses. A user sees records only if their role has the read permission, and only within the role's jurisdiction: all counties, or the role's county list (`auth.roleCounty`). The app stamps every connection with a read-only `SESSION_CONTEXT('AppUserId')`. The procedures also enforce role permissions (`auth.udfActorCan`), so a controller defect cannot grant extra access. |
| RBAC | Roles built from table-driven permissions (`requirements/RBAC.txt`) | Each user has one role, assigned on **Users**. On **Roles**, grant Read records and choose Read, Create, Update, and Delete independently for Permits, Licenses, Financials & Bonds, and Compliance & Enforcement. Other screens, sensitive actions, and county jurisdiction have their own settings. The web app and stored procedures enforce module writes. Database deployment converts existing write grants to their equivalent per-module grants. |
| 6 | User ID/password + 6-character alphanumeric OTP | Passwords use PBKDF2-SHA256 at 600k iterations. Accounts lock after 5 failures, and the sign-in endpoints are rate-limited. The code is 6 characters drawn from A–Z/2–9, with no 0/O/1/I, and is e-mailed via SMTP. Only an HMAC of the code is stored, bound to its challenge. It expires after 5 minutes, allows 5 attempts, and is single-use; requesting a new code invalidates the old one. At most 10 codes per account per hour. Every sign-in failure shows the same message, so responses do not reveal whether an account exists or is locked. Sessions are server-side (`auth.userSession`) and checked on every request. Signing out, a password change, or a change to the user's role, active flag or counties ends them at once. Sessions also have a 12-hour absolute lifetime. |
| 7 | Log user interactions for auditing unusual activity and breach investigation | One row per request in `logs.userActivity` (user, session, path, outcome, status, duration, IP, user agent), with semantic events for sign-in steps, searches, creates and updates, status changes, PII reveals and denials. Writes are batched in the background. The table is append-only for the app: direct writes are denied and the only path is the procedure. The **Audit Log** page has a filterable grid and an **Unusual activity** report: repeated failures, lockouts, many IPs, off-hours activity, bulk reads, frequent SSN reveals and denials. Each row carries the request's correlation ID, which error pages show as a reference. A background job e-mails new high-severity findings to `Security:Alerts:Recipients`. Every procedure also records to `logs.ExecutionLog`, and DDL changes are recorded by the change-logging subsystem. Events are structured and versioned: event ID, actor type, operation, reason code, SSN disclosure category (full, masked, none), result count, host, and a per-instance sequence. Free text is cleaned: anything SSN-shaped is redacted, and unknown user names are stored as a keyed hash. Events survive a database outage in an encrypted spool, and the alert job raises missing events, writer outages and clock drift. Optional SQL Server Audit records direct database access (`deploy.ps1 -ServerAuditPath`). `tools/Export-AuditEvidence.ps1` preserves a case. |
| 8 | Remove "transactions" | Navigation, headings and columns say **Permits** / **Licenses** (e.g. "Permit number", not "Transaction #"). No UI text uses the word. |

## Running it locally

Prerequisites: .NET 9 SDK, Node 20+, SQL Server 2022, `sqlcmd`.

1. **Deploy the database.** The script is re-runnable and safe on an existing database. Add
   `-ServerAuditPath <folder>` to turn on SQL Server Audit (needs sysadmin or securityadmin, and a folder the SQL
   Server service account can write).
   ```powershell
   cd src\database
   .\deploy.ps1 -Server '.\PORTAL' -Database SMOG -AppLogin smog_app -AppPassword (Read-Host -AsSecureString)
   ```
2. **Point the app at it** with a user secret, so no password goes in a file:
   ```powershell
   cd src\Smog.Web
   dotnet user-secrets set ConnectionStrings:Smog "Server=.\PORTAL;Database=SMOG;User ID=smog_app;Password=...;TrustServerCertificate=true"
   ```
3. **Run.** The first Debug build runs `npm install` and `npm run build` in `ClientApp` if the client has not been built yet.
   ```powershell
   dotnet run --launch-profile http     # http://localhost:5170
   ```
   A freshly deployed database is empty: the app no longer adds accounts or records by itself. Sign-in and password
   reset codes are written to the console log in Development.

### Demo data

To get a realistic registry to sign in to (eight staff accounts across the Administrator, Program Manager,
Supervisor, Permit and Inspector roles; 500 licenses; about 2,150 permits with their bonds, fees, annual reports, blast
records, notices of violation and full workflow history), build the demo database instead of step 1:

```powershell
cd src\demo
.\New-DemoDatabase.ps1 -Server '.\PORTAL'          # creates SMOG_Demo; add -Recreate to rebuild it
```

Then point the connection string at `SMOG_Demo` as in step 2. Each account gets a random password, saved only in
`Smog.Web\App_Data\Demo-sign-ins.json` on your machine. [demo/README.md](demo/README.md) describes every account and
record it creates, and the rules it follows.

Front-end work: `cd Smog.Web\ClientApp`, then `npm run watch`. Tests: `dotnet test` from `src`.

### Password recovery

Users can select **Forgot your password?** on the sign-in screen and enter their user name. SMOG sends a one-time
code to the account's registered email address. The user enters it in the requesting browser, then chooses a new
password. The code lasts five minutes. A completed reset ends all of the account's sessions, sends a confirmation
email, and returns the user to sign-in. Reset requests, deliveries and attempts are recorded in `logs.userActivity`.

### System alerts

After an approved database change, give the web server maintainer the signature printed by `deploy.ps1` or returned by
`EXEC util.uspGetDatabaseSignature;`. The maintainer sets the top-level `DatabaseSignature` in the deployed
`appsettings.json` next to `Smog.Web.dll` and saves the file. SMOG reloads this value while it runs.
This file is the sole source of the signature.

The sign-in page shows a warning when the configured signature differs. Signed-in pages check once a minute. The bell
shows the three latest deliveries and links to the user's full notification history. The dashboard shows record alerts.
Viewing the latest alert from the bell or notification history marks deliveries through that alert as read and clears
the signed-in user's warning and bell dot. They return when a new change is delivered.
Each database change after the configured baseline is recorded once per recipient when their authenticated browser
checks for notices. Sign-in and record actions continue during a mismatch.

The temporal `util.databaseSignature` table records database-scoped object DDL. The workstation name comes from the
SQL client and the IP address is the peer reported by SQL Server, when available.
[DDL event groups](https://learn.microsoft.com/en-us/sql/relational-databases/triggers/ddl-event-groups?view=sql-server-ver16)
[SQL Server workstation name](https://learn.microsoft.com/en-us/sql/t-sql/functions/host-name-transact-sql)

## Production configuration

Supply these through environment variables or a key vault, never `appsettings.json`:

- `ConnectionStrings__Smog`
- `Security__OtpHmacKey`: Base64, 32+ bytes
- `Security__PiiEncryptionKey`: Base64, exactly 32 bytes. **Losing it makes stored SSNs unreadable.**
- `Smtp__*` for sign-in codes, password reset codes and password reset notices
- `DataProtection__KeysPath`: shared folder for cookie keys when running more than one instance
- `Security__Alerts__Recipients__0` (and `__1`, ...): the mailbox that receives security alerts. Set
  `Security__Alerts__Enabled=false` on all but one instance.
- `Auditing__SpoolPath`: a local folder outside the site, writable only by the app pool identity. Audit events wait
  here, encrypted, while the database cannot be written. The default is `App_Data/audit-spool`.
- `AllowedHosts`: the production host name(s)
- The connection string must use `Encrypt=True` with a trusted certificate (the development example's
  `TrustServerCertificate=true` is for local use only)

Limits with sensible defaults, tunable per environment: `Security__SignInRequestsPerMinute` (60 per IP),
`Security__ReadRequestsPerMinute` (120 per user), `Security__MaxSsnRevealsPerHour` / `PerDay` (20 / 60 per user),
`Security__MaxOtpCodesPerHour` (10 sign-in codes per account), `Security__MaxPasswordResetCodesPerHour` (5 reset codes per account),
and `Security__AbsoluteSessionLifetimeMinutes` (720). Audit settings:
`Auditing__QueueCapacity` (50,000 events), `Auditing__HeartbeatMinutes` (5), `Security__Alerts__AuditWriteFailureMinutes` (5)
and `Security__Alerts__ClockSkewAlertMs` (5,000). The containment
runbook (sign a user out everywhere, disable an account, pause SSN reveals) is in [SECURITY-REVIEW.md](SECURITY-REVIEW.md).

Run on ASP.NET Core 9.0.23 or later (on IIS, install the ASP.NET Core 9.0 Hosting Bundle), and keep applying monthly updates.

### Trusted ingress

- **Direct Cloudflare proxying.** Set `ForwardedHeaders__Cloudflare__Enabled=true` when Cloudflare connects directly to
  SMOG. The `ForwardedHeaders:Cloudflare:Networks` list contains Cloudflare's published IPv4 and IPv6 ranges. Keep that list
  current and restrict origin access to your Cloudflare ingress, for example with hostname-specific Authenticated Origin
  Pulls. SMOG uses the single `CF-Connecting-IP` value from a matching connection as the forwarded client address.
  [Cloudflare IP ranges](https://www.cloudflare.com/ips/) · [Cloudflare origin protection](https://developers.cloudflare.com/fundamentals/security/protect-your-origin-server/)
- **An intermediate reverse proxy or tunnel connector.** Configure the trusted ingress to verify the Cloudflare traffic
  and overwrite `X-Forwarded-For` with the visitor IP before forwarding to SMOG. Set
  `ForwardedHeaders__KnownProxies__0` (and additional indices as needed) to the address SMOG sees for its immediate proxy.
  ASP.NET Core's loopback trust also supports a local ingress. [Cloudflare visitor IP guidance](https://developers.cloudflare.com/support/troubleshooting/restoring-visitor-ips/restoring-original-visitor-ips/)

Apply the database deployment scripts to add `logs.userActivity.proxyIpAddress` and expose it in the Audit Log.
`ipAddress` holds the effective client IP. `proxyIpAddress` holds the immediate peer captured before forwarding when a
proxy is identified. Earlier rows and direct connections have `NULL` in the new field.

## Database conventions

The SQL follows the project's `ponytail-sql-objects` skill:

- every table has the seven audit columns and an AFTER UPDATE audit trigger
- soft delete only
- `MS_Description` on every table and column; the in-app Data Dictionary reads these live
- header blocks on every object
- write procedures fully instrumented, reads error-only
- every script is re-runnable

`00_foundation` holds copies of the skill's installer scripts. Validate any change with:

```
python .claude\hooks\validate-sql.py src\database
```

## Decisions and assumptions to confirm

- **Fiscal-year permit numbers** are `<FY>-<SP|GO>-<nnnn>`, using Maryland's fiscal year (FY27 starts 1 July 2026), e.g.
  `27-SP-0001`. The wireframe showed `26-` while also saying FY27, so confirm which year label MDE wants.
- **Roles** carry a county jurisdiction and can be assigned to multiple users. To combine read-only Permits and Licenses
  with full Financials & Bonds and Compliance & Enforcement access, select Read records and Read for all four modules,
  then select Create, Update, and Delete in Financials & Bonds and Compliance & Enforcement.
- **SSNs** are encrypted in the application (AES-256-GCM) and shown masked. Revealing one needs the Administrator or
  Program Manager role and is audited.
- **OTP delivery** is by e-mail. SMS would need a provider; `IOtpDelivery` is the place to add it.
- The wireframe's "FoxPro migration" and "FR-0xx" annotations were treated as design notes, not UI text.
- Dropdowns that pick a permit list up to 500 permits. Replace them with a type-ahead before the data outgrows that.

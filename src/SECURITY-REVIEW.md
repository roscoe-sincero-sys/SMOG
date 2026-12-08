# Security review: web application vulnerability and logging checklists

Review of SMOG against the four checklists in `requirements/`, 2026-12-04 and 2026-12-05:

- **Part 1** (`web_application_vulnerability_checklist.md`): the core web vulnerabilities. Results directly below.
- **Part 2** (`..._part_2.md`): integrations, concurrency, resource limits, outages and audit history. See
  [Part 2](#part-2-deeper-review-web_application_vulnerability_checklist_part_2md).
- **Part 3** (`..._part_3.md`): automated attacks and SSN protection. See
  [Part 3](#part-3-automated-attacks-and-ssn-protection-web_application_vulnerability_checklist_part_3md).
- **Part 4** (`security_logging_hardening_checklist.md`): logging for incident reconstruction. See
  [Part 4](#part-4-security-logging-hardening-security_logging_hardening_checklistmd).

Every item was checked in the code and, where it applies, tested against the running application and the SQL Server
2022 database. Gaps found were fixed and re-tested. The items in **Actions for you** need decisions or infrastructure
outside the code.

## Part 1: core checklist

| Area | Result |
|---|---|
| Broken access control | Pass. Two procedure-level business-rule gaps were fixed (see Business logic). |
| Cross-site scripting | Pass. The one `Html.Raw` was removed. |
| SQL injection | Pass, no changes. |
| Other injection and unsafe parsing | Pass (not applicable). |
| Authentication and account recovery | **Fixed**: account enumeration, OTP issuance limit, password-change rate limit. |
| Session management | **Fixed**: sessions are now server-side, revocable and rotated. |
| CSRF | Pass, no changes. |
| File uploads and downloads | Not applicable: the application has none. |
| SSRF and unsafe redirects | Pass, no changes. |
| Business logic and API overposting | **Fixed**: workflow bypass via migration parameters, bond release, duplicate payments. |
| Sensitive data and secrets | **Fixed**: `Cache-Control: no-store` on pages and API responses. |
| Deployment and browser configuration | **Fixed**: HSTS settings, `Server` header. One action for you. |
| Dependencies and patching | **Fixed**: one vulnerable transitive package; the development runtime updated to 9.0.23. Servers still need it. |
| Logging and alerting | **Fixed**: correlation IDs, e-mailed security alerts. One action for you (recipients). |

### Findings by area

#### Broken access control: pass

- Every controller requires a signed-in user (fallback policy). Write actions carry a permission policy (`CanEdit`,
  `CanApprove`, `CanRevealPii`, `CanViewAudit`, `CanManageUsers`).
- The stored procedures repeat each role check with `auth.udfActorCan`. Record access is enforced by SQL Server
  row-level security (`database/40_security/4020_rowLevelSecurity.sql`). So the database refuses access even if a
  controller check were missing.
- Tested with two accounts:
  - The county-restricted reviewer sees only Garrett and Allegany permits, bonds and dashboard counts.
  - Opening a Baltimore County permit returns 404, so the record's existence is not disclosed.
  - The reviewer is refused when creating a record in an unassigned county (RLS block predicate), revealing an SSN
    (403), approving (403), and the audit log and user administration (both page and API).
- There are no attachments or exports. Grid API responses carry only the grid columns, with no SSN, tax ID or
  owner name.

#### Cross-site scripting: pass, one hardening change

- All output goes through Razor's HTML encoding or Angular interpolation. That covers search results, errors, stored
  notes and violation reasons, the audit log details, and the HTML that htmx swaps in.
- `innerHTML` in `wwwroot/js/site.js` only ever receives constants and a number.
- The map popups are built with `textContent`.
- htmx runs with `allowEval:false`, `allowScriptTags:false` and `selfRequestsOnly:true`.
- The CSP is `script-src 'self'` with no inline script.
- A `<script>alert(1)</script>` search probe was rendered encoded.
- **Changed:** the map data was embedded with `@Html.Raw` (it was safe only because System.Text.Json escapes `<`). It
  now travels in an attribute that Razor encodes (`Views/Reports/Index.cshtml`, `wwwroot/js/site-map.js`), so the
  application has no `Html.Raw` left.

#### SQL injection: pass

- All data access is Dapper calls to stored procedures with bound parameters.
- The only inline SQL in C# sets `SESSION_CONTEXT`, also with parameters.
- No procedure uses dynamic SQL (`EXEC (...)`, `sp_executesql`).
- User-chosen sort columns are checked against an allowlist and applied through `CASE` expressions
  (`uspSearchPermits`, `uspSearchLicenses`, `uspSearchBonds`).
- The application login is least-privilege:
  - `applicationRole` has `EXECUTE` on the procedures, plus `SELECT/INSERT/UPDATE` on `dbo`.
  - It has nothing on `auth`, no `DELETE` anywhere, and direct writes to `logs.userActivity` are denied.

#### Other injection and unsafe parsing: pass

- There are no operating-system commands, template engines, LDAP or XML parsing.
- JSON is parsed by System.Text.Json and SQL Server `OPENJSON` (typed `WITH` clauses).
- E-mail bodies are plain text.

#### Authentication and account recovery: fixed

Administrators create accounts and set initial passwords. Users can request a password reset code from the sign-in page.
SMOG sends the code to the registered email in the background and shows the same request response for every user name.
The code is bound to the requesting browser and can reset a password once within five minutes. A successful reset
revokes existing sessions and requires normal sign-in.

- Already in place:
  - PBKDF2-SHA256 hashing at 600,000 iterations.
  - Lockout after 5 failed passwords.
  - A per-IP rate limit on the sign-in endpoints.
  - A 6-character code from a 32-symbol alphabet, stored only as an HMAC. It expires after 5 minutes, allows 5
    attempts and works once; a new code cancels the old one.
- **Fixed, account enumeration.**
  - Before: a locked account got its own message ("This account is temporarily locked..."), which confirmed that the
    account existed. A locked account also answered faster, because the password hash was skipped.
  - Now: every failure (unknown name, wrong password, disabled or locked) shows the same message, and the hash is
    always computed. Tested: all three cases return identical text.
  - The audit log still records the real reason.
- **Fixed, OTP issuance had no per-account limit.** `auth.uspCreateOtpChallenge` now refuses after 10 codes per user
  per hour (`Security:MaxOtpCodesPerHour`). This caps e-mail flooding and the total number of code guesses, whatever
  IP addresses the requests come from. Tested.
- **Fixed, the password change had no rate limit.** It could be used to guess the current password. It is now under
  the sign-in rate limit.
- **Changed:** the sign-in rate limit is now configurable (`Security:SignInRequestsPerMinute`). Its default was later
  raised from 10 to 60 per minute so shared office networks are not blocked (Part 3).

#### Session management: fixed

- Before, the session was only the encrypted cookie. Signing out deleted the browser's copy, but a copied cookie kept
  working until it expired, and its 30-minute sliding expiry has no maximum. Password changes did not sign out other
  sessions, and role changes took up to 5 minutes to apply.
- **Now** sessions live in a new table, `auth.userSession`. The cookie names a session, and every request checks it
  (`PrincipalRevalidator`, `auth.uspGetUserSessionState`).
  - **Sign-out ends the session in the database.** Tested: a copy of the cookie taken before sign-out gets a redirect
    to the sign-in page, and the API returns 401.
  - **Absolute lifetime of 12 hours** (`Security:AbsoluteSessionLifetimeMinutes`) on top of the 30-minute idle
    timeout. Tested by ageing a session.
  - **Rotation:** each sign-in gets a new random session ID.
    - A password change ends every other session of the user and moves the current one to a new ID. Tested.
    - When an administrator resets a password, the user's sessions end. Tested.
  - **Privilege changes:** changing a user's role, active flag or counties ends that user's sessions in the same
    transaction. Tested: removing a county from the reviewer signed them out on their next request. Disabling an
    account takes effect on the next request.
  - **The second factor is enforced in the database:** `auth.uspStartUserSession` refuses to open a session unless
    the user verified a code in the last 2 minutes that has not already opened a session. Tested.
- Cookie settings:
  - `smog.auth` is HttpOnly and SameSite=Strict, and Secure outside Development.
  - The pre-OTP cookie is data-protected, time-limited (15 minutes), HttpOnly and SameSite=Strict, scoped to
    `/Account`.

#### CSRF: pass

- Antiforgery validation is a global filter on every unsafe method, including htmx requests, which send the token in
  a header.
- Tested, each refused with 400:
  - a POST without a token;
  - a sign-out without a token;
  - a POST carrying another user's token.
- GET requests change nothing (search only writes its audit row).
- Cookies are SameSite=Strict.

#### SSRF and unsafe redirects: pass

- The server makes no outbound requests driven by users. SMTP and map tiles come from configuration, and tiles are
  fetched by the browser.
- `returnUrl` goes through `Url.IsLocalUrl` and `LocalRedirect`.
- `HX-Redirect` values are generated by `Url.Action`.

#### Business logic and API overposting: fixed

- Already in place:
  - Edit forms bind to dedicated form models and are mapped field by field, so status, number and audit fields
    cannot be posted.
  - Workflow steps that need an approver are checked in the procedure.
  - A stale or repeated approval is rejected (`expectedStatusCode`, error 50101). Tested.
- **Fixed, workflow bypass.**
  - Before: `uspSavePermit`, `uspSaveLicense` and `uspSaveViolation` accepted a starting step and a number from any
    editor; these exist for migrating legacy records. Called directly, they could create an already-issued permit and
    skip the approval workflow.
  - Now only an administrator may use them. Tested: a reviewer gets 50102.
- **Fixed, bond decisions.**
  - Before: an editor without the approver role could release a bond, or change the amount of an approved bond.
  - Now releasing a bond, or changing any term of a bond that has a decision, needs the approver role. Tested: both
    are refused with 50102.
- **Fixed, duplicate payments.** The receipt form now carries a random submission key with a unique index, so a
  double-clicked or resubmitted form posts one receipt. Tested: two submissions with one key created one row, and the
  second was answered "already posted". The button is also disabled while posting.

#### Sensitive data and secrets: fixed

- Already in place:
  - SSNs are encrypted with AES-256-GCM in the application, shown masked, and revealed only by permission, with each
    reveal audited.
  - Passwords, codes and keys are never logged; `@KeyParameters` holds identifiers only.
  - Production errors show a generic page.
  - Secrets come from user-secrets or environment variables and are blank in `appsettings.json`.
- Development-only exception: the OTP is written to the console when `Security:DevelopmentOtpToLog` is on, and it
  cannot be enabled outside Development.
- **Fixed, cache headers.** Pages and API responses had no cache directives, so permit, SSN and audit pages could
  stay in the browser cache or a proxy, including the back button after sign-out. Every non-static response now sends
  `Cache-Control: no-cache, no-store` and `Pragma: no-cache`. Versioned static files stay cacheable. Tested.

#### Deployment and browser configuration: fixed, one action

- Already in place:
  - HTTPS redirection.
  - The CSP shown above, `X-Frame-Options: DENY`, `nosniff`, `Referrer-Policy`, `Permissions-Policy` and COOP.
  - No CORS.
  - The developer exception page only in Development.
  - No sample pages, Swagger or legacy handlers.
- **Changed:**
  - HSTS is now 1 year with `includeSubDomains`; it was 30 days.
  - Kestrel no longer sends a `Server` header.
  - API 401/403 responses no longer render an HTML status page.
- Accepted: `style-src 'unsafe-inline'`, which Angular component styles and Leaflet need. Scripts remain `'self'` only.

#### Dependencies and patching: fixed, one action

- **Fixed:** `System.Security.Cryptography.Pkcs` 9.0.11, brought in by Microsoft.Data.SqlClient, has a high and a
  moderate advisory (GHSA-846f-f764-76mx, GHSA-2fmv-rv2c-59x7). It is now pinned to 9.0.23, and
  `dotnet list package --vulnerable --include-transitive` reports none.
- `npm audit`: 0 vulnerabilities. The client libraries are USWDS 3.14.0, htmx 2.0.11, Leaflet 1.9.4 and Angular 22.3.
  They are served locally from `wwwroot/lib`.
- **Runtime:** ASP.NET Core updated from 9.0.2 to 9.0.23 on the development machine (SDK 9.0.321). Servers: see Actions for you.

#### Logging and alerting: fixed, one action

- Already in place: one audit row per request in `logs.userActivity`, with timestamps and outcomes. It covers failed
  sign-ins, lockouts, OTP failures, access denials, PII reveals, user administration and password resets. It is
  append-only for the application, and DDL changes are recorded separately.
- **Fixed, correlation IDs.**
  - Each audit row now stores the request's W3C trace ID (`correlationId`).
  - Error pages show it as "Reference: ...".
  - The application log includes it in its scopes.
  - The Audit Log grid can filter by it.
  - Tested: a 404's reference finds exactly its audit row.
- **New event types:**
  - `SESSION_ENDED`: a refused or revoked session.
  - `PASSWORD_CHANGE`: a user changing their own password.
  - Administrator password resets and privilege changes stay under `USER_ADMIN`, and the alert job reports them as
    `USER_ADMINISTRATION`.
- **Fixed, alerting.** Before, unusual activity had to be looked up on the Audit Log page. Now:
  - A background job (`SecurityAlertService`) runs the same rules every 15 minutes.
  - It e-mails new high-severity findings to `Security:Alerts:Recipients`: repeated failed sign-ins, lockouts,
    frequent SSN reveals, and the new account-administration finding.
  - Each alert is also written to the application log as a `SECURITY ALERT` warning.
  - Tested: it raised alerts for the lockout and failed sign-ins caused by these tests.

### One sensitive workflow end to end: approving a permit

1. **Button:** `Views/Permits/Details.cshtml:6` shows the approve button only to users with edit rights, plus the
   approver role when the next step is an MDE decision. This is guidance only.
2. **Request:** an htmx POST to `/Permits/Advance/{id}`. Its antiforgery token is checked by the global filter, and
   the session is checked against `auth.userSession`.
3. **Handler:** `PermitsController.Advance` (`Controllers/PermitsController.cs:44`) requires the `CanEdit` policy. It
   passes the step the user saw (`expectedStatusCode`).
4. **Record check:** the connection carries the user's `SESSION_CONTEXT`, so row-level security hides the permit if
   it is outside the user's counties. The procedure then reports "not found".
5. **Rule check:** `dbo.uspAdvancePermitStatus` locks the permit row (`UPDLOCK, HOLDLOCK`). It rejects a stale step
   (50101, so a double-submit cannot approve twice) and refuses an approver-only step without `canApprove` (50102).
   Tested: a reviewer gets "This step is an MDE decision and requires an approver role."
6. **Record:** the step change and its `workflowEvent` history row commit together, and the procedure writes its
   `logs.ExecutionLog` row.
7. **Response and audit:** success redirects to the permit. A refusal is announced in the page's live region.
   `logs.userActivity` records the outcome (`STATUS_CHANGE`, or `ACCESS_DENIED`) with the correlation ID.

## Part 2: deeper review (`web_application_vulnerability_checklist_part_2.md`)

Environment for every result below:
- Development build on the local machine, ASP.NET Core 9.0.23.
- SQL Server 2022 Developer (`.\PORTAL`, database `SMOG`), deployed from `src/database` as of 2026-12-04.
- Roles exercised: Administrator, Program Manager, Staff Reviewer (Garrett and Allegany counties) and Auditor.
- Synthetic data only: the demo SSNs use the never-issued 999 prefix.

| Check | Result | Component reviewed | Evidence |
|---|---|---|---|
| Cross-organization data isolation | **Pass** (counties) / N/A (organizations) | RLS policy, every `dbo.usp*` read, `SecurityAlertService` | See note 1. |
| Permissions after a role change | **Pass** | `auth.uspSaveUser`, `auth.uspGetUserSessionState`, `PrincipalRevalidator` | Revocation is immediate (note 2). Tested: removing a county signed the reviewer out on their next request. |
| Concurrent approvals and retries | **Fixed** | `uspAdvancePermitStatus`, `uspSavePermit`, `uspSaveLicense`, `uspSaveViolation` | See note 3. |
| Spreadsheet formula injection | Not applicable | — | No CSV or Excel export exists. See note 4. |
| Malicious documents and archives | Not applicable | — | No uploads. Request bodies are capped at 1 MB. |
| Resource exhaustion | **Fixed** | Kestrel limits, procedure paging, list procedures | See note 5. |
| Unsafe behavior during outages | **Pass** | Cookie validation, error handling, activity writer | See note 6. |
| Reverse-proxy trust | **Pass** (code) / Not verified (deployment) | `ForwardedHeadersOptions` | See note 7. |
| Clickjacking | **Pass** | `SecurityHeadersMiddleware` | `frame-ancestors 'none'` and `X-Frame-Options: DENY` on every response; no page needs embedding. |
| Signed document links | Not applicable | — | The only e-mail carries the sign-in code and has no link. There are no documents. |
| OAuth, OpenID Connect, SSO | Not applicable | — | The application uses its own password plus a one-time code. |
| Inbound webhooks | Not applicable | — | None. |
| WebSockets and SignalR | Not applicable | — | None. |
| Nonproduction data and credentials | **Fixed** | `Program.cs` startup guards, `src/demo` (demo database builder), `appsettings.Development.json` | See note 8. |
| Backups and audit history | **Fixed** (application) / Not verified (backups) | `dbo.workflowEvent`, `logs.userActivity`, `logs.piiDisclosure` | See note 9. |

**Notes:**

1. **Cross-organization data isolation.** SMOG is one agency, so there is no organization tenancy.
   - Its data scope is the county assignment. Row-level security applies it to every query on permits and their bonds,
     violations, reports, blast records and receipts: searches, the dashboard, alerts, the map, reports and global
     search. There is no application cache.
   - The alert job reads across counties, but it only reports to the security mailbox.
2. **Permissions after a role change.** A change of role, active flag or counties ends the user's server-side sessions
   in the same transaction, and every request checks the session. There are no API tokens, pending downloads or queued
   work to revoke.
3. **Concurrent approvals and retries.** Two simultaneous approvals of one permit were sent:
   - One committed (204 with redirect). The other was refused as "Changed by someone else" (row lock plus the
     expected-step check).
   - Exactly one history row was written, in the same transaction as the step change. No notifications are sent.
   - **New:** creating a permit, license or violation is now idempotent. Each form carries a submission key with a
     unique index. Tested: two submissions of each created one record.
4. **Spreadsheet formula injection.** If an export is added, it must neutralize leading `= + - @` and tab or CR
   characters.
5. **Resource exhaustion.**
   - Already in place:
     - Page sizes are clamped to 100 for the grids and 200 for the audit log, and the procedures reject anything over 500.
     - The unusual-activity window is capped at 90 days.
     - Global search returns 5 per type.
     - SQL commands time out at 30 seconds.
     - The activity queue is bounded at 50,000 events. (Corrected in Part 4: this was not true until then; see finding 1.)
   - **New:**
     - Request bodies are limited to 1 MB.
     - The violations list returns at most 200 (open first, with a "showing 200 of N" note), the map at most 1,000 and
       alerts at most 50. Before, all three were unbounded.
     - There is a per-user read rate limit (Part 3).
   - Tested:
     - `pageSize=100000` was served as 200.
     - A 2 MB post was refused.
6. **Unsafe behavior during outages.** Tested in Production mode with the database unreachable:
   - The sign-in page still loads.
   - A sign-in attempt and an existing session both get a generic error page with a reference number (HTTP 500). Access
     is never granted, there is no redirect loop, and no stack trace or connection details appear.
   - Workflow writes are single transactions with `XACT_ABORT`, so a failure leaves the previous state.
   - The activity writer keeps failed batches and retries them.
7. **Reverse-proxy trust.** Forwarded IP and scheme are honoured only from proxies listed in
   `ForwardedHeaders:KnownProxies`; ASP.NET Core also trusts loopback by default. `X-Forwarded-Host` is not honoured.
   Whether the origin can be reached without passing through the proxy can only be checked on the servers.
8. **Nonproduction data and credentials.** The web app no longer seeds anything at startup. Demo accounts and data
   come only from `src/demo/New-DemoDatabase.ps1`, run by hand into its own database (`SMOG_Demo` by default); it
   refuses a database that already has users, licenses or permits. Demo passwords are random per build and saved only
   in the local `App_Data/Demo-sign-ins.json`, not in any configuration file. The demo SSNs are synthetic (999 prefix,
   never issued), and sign-in codes go to the log only in Development. Production secrets come from environment variables
   and are blank in `appsettings.json`. **New:**
   - The app refuses to start if the code or SSN encryption key is missing. Tested: it stopped with "Security:OtpHmacKey
     is not configured".
   - The Development environment refuses to start on any address other than localhost, so a staging server cannot be
     run with demo accounts and logged codes. Tested with `http://0.0.0.0:5199`.
9. **Backups and audit history.**
   - Before: the permit and license approval history (`dbo.workflowEvent`) could be rewritten by the application login,
     because of its `UPDATE` grant on `dbo`.
   - **Now:** direct `INSERT`, `UPDATE` and `DELETE` are denied to `applicationRole` and `readOnlyRole`. The workflow
     procedures still write through ownership chaining.
   - Tested as `smog_app`, each refused with error 229: updating or inserting history, deleting user activity, writing
     the SSN disclosure log, and reading `auth`.
   - Backups: SSNs are encrypted by the application, so backups hold only ciphertext. Restricting and logging backup and
     restore access is a server task (see Actions).

## Part 3: automated attacks and SSN protection (`web_application_vulnerability_checklist_part_3.md`)

### Deployed attack surface

| Item | Result | Evidence |
|---|---|---|
| Inventory reachable entry points | **Pass** (application) / Not verified (hosting) | See the inventory below. IIS sites, host names, proxies and WAF are outside this repository. |
| Controls across the request path | **Pass** (application) | See the request path below. |
| Staging and vendor environments | Not verified | No staging or vendor environment exists yet. No third party receives SSNs. Staging must use synthetic data and its own `smog_app` login and keys. |
| Deployment drift | Not verified | Approved configuration to compare against: `src/README.md` (production settings) and this document. |

Every request passes, in order:
1. forwarded headers;
2. security headers and `no-store`;
3. authentication and the server-side session check;
4. the activity audit;
5. rate limits;
6. authorization (the fallback policy requires sign-in);
7. antiforgery;
8. row-level security and role checks in the database.

No route skips a stage it needs. The only anonymous routes are sign-in, the status and error pages, and static files.

**Entry point inventory** (the application's whole surface; all owned by the SMOG application team):

| Route | Who | Notes |
|---|---|---|
| `GET/POST /Account/Login`, `/Account/Verify`, `POST /Account/Resend` | Anonymous | Sign-in. Per-IP rate limit, per-account lockout and code limit. |
| `POST /Account/Logout`, `/Account/KeepAlive`, `GET/POST /Account/ChangePassword`, `GET /Account/AccessDenied` | Signed in | Change password is rate-limited. |
| `GET /`, `/Home/Alerts`, `/Home/Search` | Signed in | Search has the per-user read limit. |
| `/Home/Status/{code}`, `/Home/Error` | Anonymous | Error pages only. |
| `/Permits/*`, `/Licenses/*` (Index, Details, Tab, MaskSsn) | Signed in | RLS applies. |
| `POST /Permits/Advance`, `Save`, `AddAnnualReport`, `AddBlastRecord`; `/Licenses/Advance`, `Save`; `GET Create`, `Edit` | `CanEdit` | The database also checks approver steps. |
| `POST /Permits/RevealSsn`, `/Licenses/RevealSsn` | `CanRevealPii` | Database quota and disclosure log. |
| `/Financials/*` | Signed in; writes `CanEdit` | |
| `/Compliance/*` | Signed in; writes `CanEdit` | The list has the per-user read limit. |
| `/Reports`, `/Dictionary` | Signed in | |
| `/Audit/*`, `GET /api/activity` | `CanViewAudit` | |
| `/Users/*` (including `POST EndSessions`) | `CanManageUsers` | |
| `GET /api/permits`, `/api/licenses`, `/api/bonds` | Signed in | Per-user read limit. |
| `/lib/*`, `/app/*`, `/css/*`, `/js/*`, `/favicon.ico` | Anonymous | Static files only. No source maps in production builds. |

There are no admin tools outside `/Users`, no legacy handlers, no file or report download URLs, no versioned API, and
no vendor integrations.

### Automated abuse controls

| Item | Result | Evidence |
|---|---|---|
| Protect sign-in and recovery | **Fixed** | See note 1. |
| Server-side quotas on sensitive actions | **Fixed** | See note 2. |
| Edge controls and capacity | Not verified | No WAF, bot management or DDoS service is part of this repository. See Actions. |
| Detect abuse across layers | **Fixed** | See note 3. |
| Exercise containment | **Fixed** (application) / staging rehearsal not done | See note 4. |

**Notes:**

1. **Protect sign-in and recovery.**
   - Account signals: lockout after 5 wrong passwords, at most 10 codes per hour per account, and 5 guesses per code.
     These are kept in the database, so they apply across instances and source addresses.
   - Source signal: a per-IP limit on sign-in requests. **Changed from 10 to 60 per minute** so that an office behind
     one address is not locked out at 9 a.m. Targeted guessing is still stopped by the account signals, and lockout is
     per account, not per network.
   - **New detection** of attacks spread across addresses:
     - one account failing from 3 or more IPs;
     - one IP failing against 5 or more user names (password spraying);
     - 20 or more user names failing in the window.
   - Tested: a 6-name spray raised `PASSWORD_SPRAYING`.
   - Registration is administrator-managed. Self-service recovery uses a separate one-time email code with the same per-IP rate limit as sign-in and a five-code hourly limit per account by default.
2. **Server-side quotas on sensitive actions.**
   - **SSN reveals:** at most 20 per hour and 60 per day per user (`Security:MaxSsnRevealsPerHour` and `PerDay`).
     - The count comes from `logs.piiDisclosure` in the reveal procedure, so it holds across instances.
     - If the database is unavailable, the reveal fails closed.
     - Tested with a limit of 3: three reveals, then "Limit reached" (429), and exactly three disclosure rows.
   - **Searches and bulk reads:** the grid APIs, global search and the violations list are limited to 120 requests per
     minute per user (`Security:ReadRequestsPerMinute`). This limit is held in memory, so it is per instance.
     - Tested with a limit of 20: 25 rapid reads gave 17 successes and 8 refusals (429), and another user was
       unaffected.
   - Every refusal is audited as `RATE_LIMITED`, and repeated refusals raise an alert.
   - There are no reports to download and no exports.
3. **Detect abuse across layers.** The alert job and the Unusual activity page now also report
   `PRIVILEGE_CHANGE_THEN_SENSITIVE_READS`: an account whose access was changed, followed within 24 hours by SSN
   reveals or bulk reads. This is the checklist's "privilege grant followed by bulk export". The new findings
   (`DISTRIBUTED_FAILED_SIGN_INS`, `PASSWORD_SPRAYING`, `SIGN_IN_FAILURE_SPIKE`, `RATE_LIMITED`) join the existing ones.
   The correlation ID ties an alert, the audit row and the application log together.
4. **Exercise containment.** See the runbook below. Tested: "Sign out everywhere" ended the reviewer's session at
   once, and a non-administrator calling the procedure was refused (50102).

**Containment runbook** (owner: the SMOG administrator on duty; the DBA for the database actions):

| Action | How | Takes effect |
|---|---|---|
| Revoke a user's sessions | Users > the user > **Sign out everywhere** | Next request |
| Disable an account | Users > the user > clear **Account active** > Save | Next request; the user cannot sign in again |
| Remove a permission from everyone (e.g. pause all SSN reveals) | Roles > each role > clear **Reveal SSN** > Save. (DBA alternative: `UPDATE auth.role SET canRevealPii = 0;`.) Deployments no longer restore role settings. | Next request; the database checks the flag live, and the role's users are signed out |
| Disable the application's database credential | DBA: `ALTER LOGIN smog_app DISABLE;` | New connections; the application stops serving data |
| Restrict a source address | Edge/WAF rule, or IIS IP restrictions | Per the edge platform |

Rehearse these in staging and name the production owner of each.

### SSN-specific review

| Item | Result | Evidence |
|---|---|---|
| Full SSN lifecycle | **Pass** | See the lifecycle below. |
| Server-side masking and minimization | **Fixed** | See note 5. |
| Permissions by action | **Pass**; fresh authentication: decision for you | See the matrix below. |
| Protection outside the browser | **Pass** (application) / Not verified (servers) | See note 6. |
| Export handling | Not applicable | No export of any kind exists, with or without SSNs. |
| Caches and telemetry | **Pass** | `no-cache, no-store` on every page and fragment (Part 1); no service worker; no analytics or session replay (the CSP allows scripts from the application only); map tiles receive only the site's origin as referrer. |

**SSN lifecycle:**
1. **Collected** only in the permit and license edit forms, in a POST body.
2. **Encrypted** in the application with AES-256-GCM (`PiiProtector`) before reaching the database, which also keeps
   the last four digits for display.
3. **Viewed** masked by default. A full reveal is a POST with permission, audited in `logs.userActivity`, recorded in
   `logs.piiDisclosure` and subject to the quota.
4. **Not used** in exports, integrations, temporary files, generated reports, URLs, e-mails or telemetry.
5. **Backups** hold ciphertext only.
6. **Disposal:** records are soft-deleted, so the ciphertext is retained. Set a retention rule (see Actions).
7. **Business need:** identifying the permit owner and licensee for MDE enforcement.

**Notes:**

5. **Server-side masking and minimization.** Tested:
   - The details pages, edit pages, the owner tab and the grid APIs contained no full SSN.
   - The views never return the cipher column.
   - **Fixed:** a full SSN typed into a permit or license form was written back into the page when the form failed
     validation. SSN fields are now never re-displayed (`NoEcho`). Tested: a failed form with `999-12-3456` returned no
     copy of it.
6. **Protection outside the browser.**
   - The application login cannot read `auth` and can read only ciphertext in `dbo`. Direct SQL access by DBAs sees
     ciphertext too.
   - The key lives outside the database (`Security__PiiEncryptionKey`).
   - In transit: the development connection string uses `TrustServerCertificate=true`. Production must use
     `Encrypt=True` with a trusted certificate (see Actions).
   - At rest beyond the SSN column, use TDE and encrypted backups (see Actions).
   - There is no key rotation yet. The ciphertext carries a version byte, so a key ring can be added.

**Permissions by action** (the built-in roles as of the RBAC change, 2026-12-05; administrators can now change them on
the Roles screen, see [RBAC](#role-based-access-control-requirementsrbactxt-2026-12-05)):

| Action | Administrator | Program Manager | Supervisor | Staff | Auditor | Enforced in |
|---|---|---|---|---|---|---|
| See last four digits | Yes | Yes | Yes | Garrett, Allegany | Yes | Views + RLS (read + jurisdiction) |
| Reveal full SSN | Yes (quota) | Yes (quota) | Yes (quota) | No | No | Policy + `uspGet*Ssn` (`revealPii`) |
| Enter or replace SSN | Yes | Yes | Yes | Garrett, Allegany | No | Policy + `uspSave*` (`insert` / `update`) + RLS |
| Search by SSN | No one | | | | Not supported |
| Print or export | No one (beyond printing a revealed page) | | | | No export exists |
| Job or integration access | None | | | | The alert job reads activity counts only |

The background job never reads SSNs. Direct database access by `smog_app` or `readOnlyRole` yields ciphertext only.

### Review evidence

- All testing used synthetic identifiers (999-prefix SSNs) and the demo accounts in a local Development environment.
- No real SSNs or credentials appear in this document. The responses and stores listed above were inspected for
  unintended copies.
- Results follow the requested format: Pass, Fail, Not applicable, or Not verified, with component, role and evidence.
  - Environment and version: see the start of Part 2.
  - Owner: the SMOG application team for code items; MDE operations for "Not verified" hosting items.
  - Retest: every Fixed item was retested after the change, with the result shown.
- Staging-to-production differences that must be verified on the servers are listed in Actions.

## Part 4: security logging hardening (`security_logging_hardening_checklist.md`)

Reviewed and tested 2026-12-05 in the environment described at the start of Part 2, with synthetic values only
(999-prefix SSNs; a made-up password typed as a user name).

**Answer to the checklist's acceptance test.** Yes, with the actions listed below. From the audit trail alone, a
reviewer can reconstruct every full-SSN disclosure (who, which record, when, which session and address) and confirm it
against a second, independent ledger. No exports or downloads exist, so there are none to reconstruct. Missing events
now show up, and an outage of the audit writer is e-mailed while it is happening. None of the stores holds an SSN.
Six gaps were found and fixed. The remaining gaps are infrastructure: the security mailbox, a SIEM or protected copy,
retention decisions, and IIS log settings.

### Findings fixed

| # | Finding | Before | Now |
|---|---|---|---|
| 1 | **The audit queue had no limit, and a database outage made it retry in a tight loop.** | The in-memory queue was unbounded, and the 50,000-event cap (claimed in Part 2, note 5) never applied: it guarded a list that never held more than 200. While the database was unreachable, the writer retried with no delay, and on a crash or restart everything queued was lost without trace. | The queue is bounded (`Auditing:QueueCapacity`, 50,000), and anything that does not fit is counted and recorded as `AUDIT_GAP`. Retries back off from 2 s to 60 s. While the database cannot be written, queued events go to an encrypted, authenticated spool on disk (`Auditing:SpoolPath`, ASP.NET Core data protection), which is replayed when writes succeed. A shutdown during an outage spools instead of discarding. |
| 2 | **The same event could be recorded twice, and missing events were invisible.** | No event id. A batch whose acknowledgement was lost would be inserted again on retry. Nothing showed whether events were missing. | Every event has an `eventId` (unique index), and the insert procedure skips ids it already holds. Every process numbers its events (`instanceId`, `sequenceNumber`) and records `AUDIT_WRITER_STARTED`, an `AUDIT_HEARTBEAT` every 5 minutes and `AUDIT_WRITER_STOPPED`. New `logs.uspGetAuditHealth` reports each instance's state, sequence gaps, reported losses and clock drift. |
| 3 | **Sensitive values could reach the audit trail.** | Search terms were stored as typed, so an SSN typed into a search box was stored too. A user name that matched no account was stored as typed, and it is often a password typed into the wrong box. The raw session token was stored in every row. `uspVerifyOtpChallenge` wrote the sign-in challenge token to `logs.ExecutionLog`. | Every free-text field passes through `AuditText.Clean`: control characters are removed, anything SSN-shaped (nine digits, any separators) becomes `[redacted]`, and the value is cut to the column width. An unknown user name is stored as `unknown:` plus a keyed hash, which still counts for the spraying rules. Sessions are stored as a non-secret reference (first 16 hex of SHA-256 of the token; the SQL is in the column description). The challenge token is no longer logged. |
| 4 | **A client could choose its own correlation id.** | ASP.NET Core takes the trace id from an inbound `traceparent` header. Any caller could pick the id its requests are recorded under, including one that collides with another request's. | Trace ids are issued by the server (`ServerIssuedTraceIds`), and inbound headers are ignored. Every response carries `X-Request-Id`, so IIS or the proxy can log the same id. |
| 5 | **Events lacked the fields the checklist names.** | No schema version, actor type, operation, reason code, disclosure category, result count, environment or host. A request refused before its action ran had no target record. | Schema version 2 adds `eventId`, `schemaVersion`, `actorType` (USER, ANONYMOUS, SERVICE), `routeTemplate` (e.g. `Permits/RevealSsn`), `reasonCode` (e.g. `WRONG_PASSWORD`, `POLICY_DENIED`, `SSN_CHANGED`), `disclosure` (FULL, MASKED, NONE), `resultCount`, `environmentName`, `hostName`. Ingestion time is the row's `createdDateUtc`. A refused request gets its target from the route (`PERMIT 3`). |
| 6 | **Nothing alerted on the audit trail itself.** | The alert job's own failures went to the application log only. A writer that stopped writing raised nothing. | The alert job checks this instance's writer in memory, so it can e-mail `AUDIT_WRITE_FAILING` while the database is down (the e-mail goes straight to SMTP). It also checks every instance's health: `AUDIT_HEARTBEAT_MISSING`, `AUDIT_WRITER_ENDED_UNEXPECTEDLY`, `AUDIT_SEQUENCE_GAP`, `AUDIT_EVENTS_LOST` and `AUDIT_CLOCK_DRIFT`. These also head the Unusual activity list. Each run of the job is recorded as a `SERVICE_JOB` event, because it reads the audit trail. |

Also new:
- **SQL Server Audit** (`database/95_serverAudit/9510_sqlServerAudit.sql`, deployed with `deploy.ps1 -ServerAuditPath`).
  It records direct access to the SSN tables, to `auth` and to the evidence in `logs`; permission, role and audit
  changes; backups and restores; and every login.
- **Evidence export** (`tools/Export-AuditEvidence.ps1`): a scoped copy of the originals into a case folder, with a
  manifest (scope, source, clocks, row counts, SHA-256 per file) and a handling log.

### Events and outcomes

| Area | Result | Evidence |
|---|---|---|
| Identity and recovery | **Pass** | Password success and failure (`WRONG_PASSWORD`, `UNKNOWN_USER`, `ACCOUNT_DISABLED`), lockout, code sent, verified and failed (`WRONG_CODE`, `CODE_EXPIRED`, `CODE_LIMIT`), session start (`OTP_VERIFIED` with its session reference), sign-out, session refusal (`SESSION_ENDED` with e.g. `SESSION_ROTATED`), own password change, and administrator password resets, role, county and active-flag changes (`USER_ADMIN`). Self-service resets record `PASSWORD_RESET_REQUESTED`, `PASSWORD_RESET_CODE_SENT` and `PASSWORD_RESET`. |
| Sensitive reads and denials | **Fixed** | A full reveal is `PII_REVEAL` with `disclosure = FULL` and status 200, plus a row in `logs.piiDisclosure` written in the reveal's own transaction. Pages that show the last four digits are `MASKED`. A refused reveal is `ACCESS_DENIED` (or `RATE_LIMITED` for the quota) with `disclosure = NONE` and the record id. Tested: manager reveal of permit 3 = FULL; reviewer = 403, `POLICY_DENIED`, NONE, PERMIT 3. Search by SSN is not supported. |
| Sensitive changes | **Pass** | `UPDATE PERMIT 3`, `reasonCode = SSN_CHANGED`, "owner SSN changed", with no value. Tested; the synthetic value appears in no log. |
| Exports and downloads | Not applicable | No export, report download or integration exists (Part 3). If one is added, it must record request, generation, delivery and a manifest of record ids, as the checklist describes. |
| Privileged and service activity | **Pass** | Administrator actions are `USER_ADMIN`. There is no impersonation or vendor access, so actor and effective identity are the same (`actorType`). Background work is recorded as `SERVICE` events (`system:security-alerts`, `system:audit-writer`). Direct database access is recorded by SQL Server Audit. |
| Security and audit changes | **Pass** (application) / **Fixed** (database) | Authorization denials, rate-limit and quota refusals, and audit-log searches (`SEARCH AUDIT_LOG`) are recorded. Permission, role and audit-configuration changes are in SQL Server Audit (`AUDIT_CHANGE_GROUP`, `*_PERMISSION_CHANGE_GROUP`, role membership), and DDL in the change-logging subsystem. There is no WAF in this repository (Part 3). |
| Logging health | **Fixed** | Heartbeats, failed writes (application log, `failedBatches`), backlog, spool, lost-event counts (`AUDIT_GAP`), sequence gaps and clock drift; see findings 1, 2 and 6. Alerts use SMTP, independent of the database. |
| Distinguish request, denial, response and download | **Pass** | Each row has the outcome and the status the server sent. `disclosure` says what the response contained. `PII_REVEAL` is written only after the value was decrypted for the response. That shows what the server sent, not that a person read it. There are no downloads. |
| Correlate requests, jobs and delivery | **Pass** | Correlation id on every row, error page and response (`X-Request-Id`). Each job run has its own id. No delivery or integration exists. |

### Fields and correlation

| Item | Result | Evidence |
|---|---|---|
| Structured, versioned events | **Fixed** | Finding 5. Events are JSON to a typed procedure, never formatted text. |
| Session, job, effective identity, disclosure, counts, IP and user agent | **Fixed** | Session reference (non-secret), job run id, `actorType`, `disclosure`, `resultCount` on searches and grid pages. IP addresses come through `ForwardedHeaders:KnownProxies` only (Part 2, note 7). |
| Correlate IIS or proxy, app and jobs; clocks | **Fixed** (application) / **Not verified** (IIS) | Server-issued id, sent as `X-Request-Id` (finding 4). IIS must be set to log that response header (see Actions). Clock: each heartbeat compares the application clock with SQL Server's; measured 27 ms, including the round trip. The alert threshold is 5 s (`Security:Alerts:ClockSkewAlertMs`). |
| SQL Server Audit | **Fixed** | See "SQL Server Audit, tested" below. |

### Keep sensitive data out of every sink

| Item | Result | Evidence |
|---|---|---|
| Allowlist at the source | **Fixed** | The event has a fixed field list (no request bodies, headers, cookies or query strings). Free text is cleaned (finding 3). Passwords, codes, tokens, cookies and reset links are never passed to it. |
| Review every sink | **Pass** after fixes | Swept, after the tests, every character column of every table in `logs`, `logsData` and `history`; the application's console log; the spool files; the SQL Server Audit file; and the evidence export. None holds the synthetic SSNs or the mistyped "password". ASP.NET HTTP logging is off. `Microsoft.AspNetCore` logs at Warning, so URLs with query strings are not logged. There is no APM. Spool files are encrypted (no readable text). The audit file has statement text, but the application never sends a plaintext SSN. |
| User-controlled fields untrusted | **Fixed** | Control characters, including Unicode line separators, are removed before storage (tested with a forged CR/LF line). The values reach the database as JSON parameters. Viewers render through Razor or Angular encoding. Alert e-mails strip control characters (Part 1). |
| Synthetic values in staging | **Pass** (local Development) | Tested success, denial, validation, outage and export paths, as above. A staging environment does not exist yet (Part 3). |

### Protect logs and verify delivery

| Item | Result | Evidence |
|---|---|---|
| Protected store, least privilege | **Pass** / one action | The application can only append, through the procedure. Direct writes to `logs.userActivity` and `logs.piiDisclosure` are denied (Part 2). Reading needs `viewAudit`, and audit searches are themselves recorded. Changes to the evidence by anyone else are recorded by SQL Server Audit (`INSERT/UPDATE/DELETE ON SCHEMA::logs`). DBAs can still change rows; the protection is that this is recorded and, once forwarded, held outside their reach (see Actions). |
| Encryption, retention, immutability, integrity | **Partly** / actions | In transit and at rest: Part 3 actions (Encrypt=True, TDE). Integrity: event ids, sequence numbers and heartbeats show missing events; the spool is authenticated. Retention and immutable storage are decisions and infrastructure (see Actions). SQL Server 2022 ledger tables were considered and not used: an append-only ledger table cannot delete any row, so routine retention would be impossible. |
| Outages, retries, saturation, recovery | **Fixed** | Tested below. Sensitive actions that pause without durable audit: **full-SSN reveals already do**. The disclosure row is written in the same transaction that returns the value, so if it cannot be written, nothing is revealed (Part 3). The per-request audit row is written asynchronously, through the spool. There are no bulk exports. |
| Retention, access and preservation agreed | **Not done** | A decision for security, privacy and records management (see Actions). Nothing deletes audit rows today. |

**Outage test** (permission to the insert procedure removed for 2 minutes, then restored):
- The writer tried 5 times in 2 minutes (backing off), not in a tight loop.
- 44 events went to 5 spool files, none readable as text.
- `AUDIT_WRITE_FAILING` was raised after 1 minute (test setting), while the database was still refusing writes.
- After the permission was restored, all 5 files were replayed and deleted. All 40 requests made during the outage are in the table.
- No event id appears twice, and the instance shows 80 of 80 events with no gaps.
- **Bug found and fixed during the test:** spooled heartbeats reached the database late and read as 106 s of clock
  drift. They are now marked `DELAYED_WRITE` and left out of the drift measure.

**Crash test:** the process was force-killed. After restart, `uspGetAuditHealth` showed the old instance as
`ENDED_WITHOUT_STOP` and the new one as `RUNNING`, and the Audit Log page listed "ended without a clean shutdown".
The clean-shutdown path (`AUDIT_WRITER_STOPPED`) was not exercised end to end; a console process could not be sent
Ctrl+C from the test harness.

**SQL Server Audit, tested:**
- **Correction to an assumption.** SQL Server records table access inside stored procedures too, even through
  ownership chaining. Unfiltered, one page produced about 30 audit records, and every reuse of a pooled connection
  produced a login record.
- The audit therefore leaves out the application login when it identifies itself as the application. The application
  now always connects as "SMOG Web".
- Result: a sign-in, search, reveal and save through the application produced **0** records. These were recorded:
  - a DBA's `SELECT ... FROM dbo.permit`;
  - an `UPDATE logs.userActivity` attempt;
  - the application login used from sqlcmd: its login, and its `SELECT ownerSsnLast4 FROM dbo.permit`.
- The program name is chosen by the client, so restrict where that login can connect from (see Actions).
- The audit file contains no SSN.
- Re-running the script changes nothing.

### Rehearse incident reconstruction

| Item | Result | Evidence |
|---|---|---|
| Alerts reach a designated responder | **Partly** / action | Rules exist for each case the checklist names, with one exception: unexpected direct SQL access is recorded by SQL Server Audit but needs a SIEM rule (there is no in-app alert). Recipients and owners are not yet named (see the table below and Actions). |
| Staging exercise with synthetic records | **Done locally** | Sign-in, full reveal, SSN change, policy denial, outage, crash, direct SQL read. Revoking access was tested in Part 3. |
| Second reviewer reconstructs | **Done once, by the reviewer** | From the exported files alone: manager's 4 full disclosures of permit 3 at 14:07:05, 14:13:34, 14:15:44 and 14:16:23 UTC. Each was matched to its session (start time, IP) and confirmed one for one against `pii_disclosure.json`. The searches show `[redacted]`. `audit_health.json` shows no missing or lost events for the window, plus one instance that ended without a clean stop. **A second person should repeat this** in staging. |
| Evidence preservation | **Done locally** | `Export-AuditEvidence.ps1` exported the case. Each file's SHA-256 re-verified against the manifest; the files are read-only; the handling log was started; the originals were not changed. The manifest records the database clock and its offset from the exporting machine (−6 ms). |

**Alerts and owners** (owners to be named by MDE; see Actions):

| Alert | Raised by | Responder (to name) |
|---|---|---|
| `PII_REVEALS`, `PRIVILEGE_CHANGE_THEN_SENSITIVE_READS`, `HEAVY_RECORD_ACCESS` | Alert job, e-mail | Security officer |
| `USER_ADMINISTRATION`, sign-in attacks, `RATE_LIMITED`, `ACCOUNT_LOCKED` | Alert job, e-mail | SMOG administrator on duty |
| `AUDIT_WRITE_FAILING`, `AUDIT_EVENTS_LOST`, `AUDIT_HEARTBEAT_MISSING`, `AUDIT_WRITER_ENDED_UNEXPECTEDLY`, `AUDIT_SEQUENCE_GAP`, `AUDIT_CLOCK_DRIFT` | Alert job, e-mail; `logs.uspGetAuditHealth` for an external monitor | Application operations |
| Direct SQL access, permission or audit change, backup or restore | SQL Server Audit (needs a SIEM rule) | DBA lead and security officer |

### Remaining limits (Part 4)

- Events still in memory when the process is killed (at most a few seconds' worth) are lost. The missing
  `AUDIT_WRITER_STOPPED` and the `ENDED_WITHOUT_STOP` state make the loss visible and bound its time window, but not
  its count.
- A four-digit search term could be the last four digits of an SSN. It is not redacted, because permit numbers and
  years look the same. Search does not match SSNs.
- Rows written before this change keep the raw session token in `sessionId`. Those sessions ended within 12 hours (the
  absolute lifetime), so the tokens no longer work.
- The spool is encrypted with the data-protection keys. If those keys are lost (no `DataProtection:KeysPath` and a
  new machine), unreplayed spool files cannot be read. They are moved to `unreadable/` and reported as `AUDIT_GAP`.

## Role-based access control (`requirements/RBAC.txt`, 2026-12-05)

Roles are now built from the ten permissions in `RBAC.txt`:
1. read records
2. update records
3. insert records
4. soft-delete records
5. reveal SSN
6. view audit logs
7. manage users
8. approve
9. jurisdiction (all counties, or a county list)
10. manage roles

A new **Roles** screen manages them (needs permission 10). The **Users** screen only assigns one role per user.

Decisions taken with you on 2026-12-05:
- The county list belongs to the role, not the user.
- Each user holds one role.
- Soft-delete applies to every record type, with a required reason.
- The Auditor keeps all counties.

| Rule | Where it is enforced | Tested |
|---|---|---|
| **Read and jurisdiction** | Row-level security: a role without read sees no records (permits, their child records and, newly, licenses). Otherwise it sees all counties or only its role's counties (`auth.roleCounty`). Pages and APIs also require `CanRead`. | A no-read role saw 0 permits and 0 licenses, even in the base table. Staff saw only Garrett and Allegany. A role limited to Baltimore County saw only Baltimore, and a Garrett permit returned 404. |
| **Insert and update are separate** | Every save procedure checks `insert` for a new record and `update` for an existing one; workflow steps need `update`. Controllers check the same. | A read+update role could edit but not create; the Auditor was refused an insert in the database (50102). |
| **Soft-delete with a reason** | `dbo.uspDeleteRecord` needs `delete`, applies RLS, and refuses a permit or license that still has dependent records. The reason goes to `dbo.recordDeletion` (written only by that procedure), and anything SSN-shaped in it is redacted. Each table's audit trigger stamps `deletedBy` and `deletedDateUtc`. A DBA can undo a deletion by setting `isDeleted` back to 0. | Staff deleted a blast record (the reason was stored, with the test SSN redacted). Deleting a permit with records was refused, and so was deleting outside the jurisdiction (not found). The Auditor and the read+update role were refused (403, recorded as `ACCESS_DENIED` with the record). |
| **No privilege escalation** | Without "manage roles", a user administrator may assign only roles no broader than their own (`auth.udfRoleIsWithin`). They also cannot change, reset the password of, or sign out a user whose role is broader. **This closed a gap found while building it:** a Program Manager could otherwise reset the Administrator's password and sign in as them. | The Program Manager was refused, in the app and directly in the database: making themselves Administrator, resetting the Administrator's password, and signing the Administrator out. The Administrator role was not offered to them. |
| **Someone can always manage roles** | `auth.uspSaveRole` refuses a change that leaves no active user with "manage roles". A role in use cannot be deleted. | Both refused (50103). |
| **Changes apply at once** | Changing a role's permissions or counties ends its users' sessions, as a user's own role change already did. | The affected user was signed out on their next request (`SESSION_PRIVILEGE_CHANGE`). |
| **Audited** | `ROLE_ADMIN` events record what a change granted or removed (e.g. `+View audit logs`, `jurisdiction Garrett -> all counties`). `USER_ADMIN` records role moves (`STAFF_EAST -> REVIEWER`), and `DELETE` events carry the reason. Failed saves are recorded. Unusual activity counts role changes under `USER_ADMINISTRATION` and adds `RECORD_DELETIONS` (5 or more deletions by one user is medium; 10 or more is high). | Seen in `logs.userActivity` for every test above. |

**Also fixed:** a request refused by a policy (e.g. opening Create without insert) was recorded as a plain redirect,
and the refusal appeared only on the follow-up "Not permitted" page, without the address that was refused. Now the
refused request itself is recorded as `ACCESS_DENIED`, with its path, operation and record.

**Conversion of the existing database** (automatic, once):
- The four roles took the permissions in `RBAC.txt`, and Supervisor was added.
- Each county-restricted role took its users' counties, but only where all its users had the same counties. Where
  they differed, the role was left with none (so it fails closed) and the deploy lists it for an administrator to
  settle.
- `auth.userCounty` and `auth.role.canEdit` are kept but no longer used.
- **Deployments no longer change existing roles.** Before, every deploy reset the built-in roles, which would have
  undone any change made by hand, including the containment runbook's "pause SSN reveals".

**Test data left in the development database:**
- Roles `STAFF_EAST` and `USERADMIN`.
- Users `east1` and `uadmin1`, now made inactive.
- A soft-deleted blast record (id 3).

### Table-driven permissions and screen access (2026-12-05, second change)

Each screen is now a separate building block, as requested: Permits, Licenses, Financials & Bonds, Compliance &
Enforcement, Reports & GIS Site Map, Data Dictionary, Audit Log, Users and Roles. A role is now:
- the four record actions (read, update, insert, soft-delete);
- the screens it may open;
- the special actions (reveal SSN, approve);
- a jurisdiction.

| What | How |
|---|---|
| **Catalog** | `auth.permission` holds every permission: code, name, description and category (record, screen or action). For a screen it also holds what the side menu shows: group, address, icon and colour. `auth.rolePermission` links roles to permissions. The old flag columns on `auth.role` are kept but no longer read (columns are never dropped). |
| **Adding a module** | Add one row to the catalog in `60_referenceData/6010_referenceData.sql`, and write the screen. The Roles screen, the role table, the side menu and the authorization policy (`perm:<code>`, built on demand by `PermissionPolicyProvider`) pick it up from the row. |
| **Enforcement** | Each module's pages and APIs require read **and** that screen. Data-level rules stay in the database: `auth.udfActorCan` and row-level security now read `auth.rolePermission`. Search results, dashboard figures and quick actions show only the modules the role can open. Screen access itself is enforced in the application: a module's procedures do not check the screen, because records appear across modules (a permit page shows its bonds and violations). |
| **Conversion** | One time only, while `auth.rolePermission` is empty (`6030_rolePermissionConversion.sql`). Every role kept exactly its access: its flags became rows; a role that could read got every module screen (as before); every role got the Data Dictionary (as before). |
| **Escalation guard** | `auth.udfRoleIsWithin` now compares permission sets, so the "no broader than your own role" rule covers screens too. |

**Tested:**
- The test role Staff - East was changed to read, update and Compliance only. Its user saw only Dashboard and
  Compliance & Enforcement in the menu, and only "Open violations" on the dashboard.
- That user was refused Permits, Licenses, Financials, Reports, Data Dictionary and Audit Log; the permits API
  returned 403.
- Adding Reports & GIS Site Map on the Roles screen added it to the menu and opened it, after the automatic sign-out.
- A fresh database got the 15 catalog entries and the five built-in roles with the expected permissions. A second
  deployment changed nothing.

### Accessibility sweep (2026-12-05)

**Result: 0 errors, 0 contrast errors and 0 alerts.**
- **Pages:** 37 page states as the Administrator, and 14 as Staff. Every screen and tab, the sign-in and code pages,
  status pages, the collapsed menu, and a 400 px wide screen.
- **How:** headless Chrome ran two checks on each page:
  - axe-core 4.14 with the WCAG 2.0 to 2.2 A and AA rules, which cover the errors and contrast errors WAVE reports;
  - a script applying WAVE's alert rules (listed below).
- **WAVE itself was not run.** It is a browser extension and cannot be automated. **Confirm with WAVE in a browser**;
  any difference would come from a rule my script approximates.
- **The alert rules checked:** redundant links, missing or skipped headings, possible headings (WAVE's documented
  rule), very small, underlined or justified text, positive tabindex, redundant title text, layout tables, missing
  fieldsets, orphaned labels, suspicious link text, links to documents, broken same-page links, accesskey and
  `noscript`.

| Found | Fixed by |
|---|---|
| Form hints at 4.27:1 on the page background (USWDS grey `#71767a`) | Hints use the muted ink `#565c65` (6.4:1 or better) |
| Sortable grid headers at 4.13:1 (link blue on the sorted-column blue) | Dark header text, 12:1 |
| The new Delete control at 2:1 on the dark receipt ledger | A light red on the ledger, 9:1 |
| *Underlined text*: text-style buttons (Show password, Reveal SSN, Send a new code, column sorting) | Bold instead of underlined; underlined on hover and focus |
| *Redundant link*: "Back to …" and "Cancel" on every form went to the same place, with no link between | The duplicate "Back to …" link was removed from form pages; Cancel stays beside Save |
| *Redundant link*: the logo and Dashboard both linked to the home page, side by side | The logo is no longer a link |
| *Noscript element* on the permit and license grids | The grids' loading text says what to do without JavaScript |

### Follow-up accessibility review (2026-12-05)

Chrome and axe-core 4.14.1 checked 108 rendered states across Administrator, Staff, Program Manager and Auditor.
The review covered the screen routes, permit tabs, validation messages, dialogs, menus, map and grid interactions.
The final sweep reported zero axe violations, including zero automated contrast violations. All 12 states
checked at 320 CSS pixels fit the viewport. Keyboard checks verified Quick action dialog focus and restoration,
map zoom, and focus return to a marker after closing its popup.

WebAIM's WAVE extension 3.3.4.0 loaded in the isolated Chrome test window. The Windows session could not
activate its report controls, so WAVE's error, contrast and alert totals remain unverified.

## Actions for you

1. **Keep the ASP.NET Core runtime patched on servers.** Done on the development machine (2026-12-04): .NET SDK
   9.0.321 is installed and the application runs on ASP.NET Core 9.0.23. It rolls forward from the 9.0.2 that Visual
   Studio installed, which stays in place for Visual Studio. Install the ASP.NET Core 9.0 Hosting Bundle (9.0.23 or
   later) on each server, and keep applying monthly updates.
2. **Set alert recipients** in production: `Security__Alerts__Recipients__0=<security mailbox>`, plus the `Smtp__*`
   settings. Without them, alerts go only to the application log. When running more than one instance, turn the job
   off on all but one (`Security__Alerts__Enabled=false`).
3. **Set `AllowedHosts`** to the production host name(s); it is `*` in `appsettings.json`. The application builds no
   absolute links from the Host header, so this is defence in depth.
4. **Lockout: decided, keep the current rules** (2026-12-04). Five wrong passwords lock an account for 15 minutes
   (`Security:MaxFailedPasswordAttempts`, `Security:LockoutMinutes`). The accepted trade-off is that anyone who knows a
   user name can keep that user locked out. Every lockout is e-mailed as a security alert, and an administrator can
   unlock an account by setting its password.
5. **Put an edge layer in front of production:** a WAF with bot management and upstream DDoS protection, alerts
   routed to the security mailbox, and the origin reachable only through it (Part 2 reverse-proxy trust; Part 3 edge
   controls). Verify it in a bounded, approved staging exercise.
6. **Database server settings:**
   - Production connection string: `Encrypt=True` with a trusted certificate, no `TrustServerCertificate`.
   - Turn on TDE and encrypted backups.
   - Restrict and log backup and restore access.
   - Give each environment its own `smog_app` login and its own keys.
7. **Rehearse the containment runbook** (Part 3) in staging and name the production owner of each action.
8. **Decide on fresh authentication for SSN reveals.** Today a reveal needs the permission, is quota-limited and is
   recorded, but needs no re-entry of the password. Re-authenticating before a reveal would add friction to routine
   work; recommended only if reveals become frequent.
9. **Set an SSN retention rule.** Soft-deleted records keep their encrypted SSN. Decide how long, and whether
   disposal should clear the ciphertext.
10. **Agree audit retention and preservation** with security, privacy and records management (Part 4): how long
    `logs.userActivity`, `logs.piiDisclosure`, `logs.ExecutionLog` and the SQL Server Audit files are kept, who may
    read them, and how a case is preserved while routine deletion continues. Nothing deletes audit rows today.
11. **Turn on SQL Server Audit in each environment:** `deploy.ps1 -ServerAuditPath <folder> -AppLogin <login>`.
    - Restrict the audit folder to the SQL Server service account and the DBA lead.
    - Forward the files to the SIEM or another store the DBAs cannot change, and alert there on direct access to
      `dbo.permit`, `dbo.license` or `auth`, on changes in `logs`, and on audit or permission changes.
    - Restrict where the application login can connect from (firewall, or a logon trigger on client address). The
      audit leaves out that login's traffic when it presents the application's program name.
    - Decide whether audited statements should fail when the audit cannot be written (`ON_FAILURE = FAIL_OPERATION`).
      Today they continue.
12. **Monitor the audit trail from outside the application:** a job or monitoring login in `readOnlyRole` that runs
    `logs.uspGetAuditHealth` every 15 minutes and alerts on `STALE`, `ENDED_WITHOUT_STOP`, `missingEvents > 0` or
    `reportedLostEvents > 0`. This keeps working when the application itself is down.
13. **Log the correlation id in IIS or the proxy:** add the `X-Request-Id` response header as a custom log field, and
    keep IIS, proxy, application and SQL servers on the same NTP source.
14. **Audit spool folder:** set `Auditing__SpoolPath` to a local folder outside the site, writable only by the
    application pool identity, and set `DataProtection__KeysPath` so the spool stays readable after a restart or on a
    new instance.
15. **Name the responders** in the Part 4 alert table, and have a second person repeat the reconstruction rehearsal
    in staging using `tools/Export-AuditEvidence.ps1`.
16. **Review the built-in roles** on the new Roles screen. The Program Manager can now manage users and read the audit
    log, as `RBAC.txt` specifies; before, it could not. Delete or adjust the test roles `STAFF_EAST` and `USERADMIN`.
17. **Run WAVE** on the main screens in a browser to confirm the automated result (0 errors, 0 contrast errors, 0
    alerts).

## Remaining limits (accepted)

- The sign-in and read rate limits are held in memory per instance. Behind a load balancer each instance counts
  separately. The per-account lockout, code limit and SSN-reveal quota apply across instances because they live in the
  database.
- A stale authentication cookie can still be decrypted until it expires, but it no longer grants access once its
  session has ended.
- Repeated submissions of annual reports are merged by permit and year; blast records have no submission key, so a
  repeated blast record could be entered twice. Payments, approvals, permits, licenses and violations are protected.
- Not security: editing a bond loads the bond from the first 500 bonds, so bonds beyond that would show "not found".
  This needs a single-bond read procedure before the register grows that large.
- Not security, fixed during testing: the number counters could issue a number that already existed (a migrated
  violation, a hand-typed receipt number), failing every later attempt the same way. Explicit numbers now move their
  counter, and `60_referenceData/6020_identifierSequenceCatchUp.sql` brings counters level with existing data at each
  deploy.
- Not security, fixed during testing: the status page showed "status 0" when the original request's form could not be
  read, for example an oversized post.

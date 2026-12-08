# SMOG Portal — Security Assessment

**Target:** `http://localhost:5170/Account/Login?ReturnUrl=%2F`
**Application:** SMOG — Surface Mining, Oil & Gas System (ASP.NET Core, US Web Design System UI)
**Date:** 2026-12-07
**Tested by:** Claude-BugHunter bundle (authorized local test — you own this site)
**Scope of this test:** The login surface **and the authenticated area**, tested with a supplied reviewer account (`reviewer`, two-factor OTP shown in the server console for this local setup). Covers: sign-in, two-factor (OTP) step, "Forgot password" flow, open-redirect behavior, session/logout handling, security headers, the authenticated dashboard, the JSON API, and **role-based access control**. All tests were non-destructive (read-only; no records were created, edited, or deleted — write probes used a non-existent record ID so nothing could change).

**Confirmed role model (from the system owner):** the `reviewer` account is intended to have **full create/read/update/delete (CRUD) on the three core modules** (Permits, Licenses, Financials) and **read-only on the Compliance module**. The findings below are judged against that intent.

---

## Plain-English summary (read this first)

**Good news: this portal is well-built, inside and out.** I ran the standard battery of attacks that bug hunters use against login pages *and* logged in to test the protected area with your reviewer account. The site defends against almost everything I tried.

I found **no high-severity or critical issues.** Every item below is either **already secure** or a **low-priority "please confirm this matches your intent"** note. Nothing here lets an attacker break in.

Everything I was unsure about in the first pass is now **resolved as safe**: the open-redirect question, whether the two-factor step could be skipped, and — after you confirmed the intended role — whether access control matches intent. In particular, the **Compliance module is correctly enforced as read-only**: I tried to write to it by sending a request straight to the server (skipping the UI) and the server rejected it with "Access Denied." That's the behavior you want.

The only items left are minor/optional hardening notes (content-type, HTTPS headers to confirm in production, a CSP tweak). None of them is a security hole.

### At-a-glance scorecard

| What I tested | Result |
|---|---|
| Clickjacking (hiding your page inside a trap site) | ✅ Blocked |
| Cross-site request forgery / CSRF | ✅ Blocked (anti-forgery token required everywhere) |
| Reflected XSS via the `ReturnUrl` box | ✅ Safe (input is escaped) |
| **Open redirect via `ReturnUrl`** | ✅ **Safe — confirmed by logging in** (was Finding 1) |
| Username enumeration on login | ✅ Safe (generic error) |
| Username enumeration on "Forgot password" | ✅ Safe (generic message) |
| Account lockout / brute-force protection | ✅ Present |
| **Two-factor (OTP) enforcement** | ✅ **Cannot be skipped** |
| **Logout / session invalidation** | ✅ **Old cookie rejected after logout** |
| **API authentication** | ✅ **Enforced (401 without a session)** |
| Information leaks (config files, source, stack traces) | ✅ None found |
| Server/framework version leakage | ✅ None found |
| **Object-ID browsing on core modules** (`/Permits/Details/{id}`) | ✅ By-design (reviewer has full CRUD on core) |
| **Create/edit on core modules** | ✅ By-design (reviewer has full CRUD on core) |
| **Compliance module enforced read-only** | ✅ **Writes blocked server-side (AccessDenied)** |
| JSON API content-type | ℹ️ Minor correctness (Finding C) |
| HSTS header (forces HTTPS) | ⚠️ Verify in production (Finding D) |
| Cookie `Secure` flag | ⚠️ Verify in production (Finding E) |
| CSP strictness (`style-src 'unsafe-inline'`) | ℹ️ Minor hardening (Finding F) |
| Partial email shown on OTP page | ℹ️ Informational (Finding G) |
| `security.txt` contact file | ℹ️ Missing (Finding H) |

**Legend:** ✅ already secure · ⚠️ confirm against your intent · ℹ️ informational only

---

## Vocabulary cheat-sheet (for beginners)

- **Header** — invisible labels a website sends with every page that tell the browser how to behave. Tools like `curl` show them.
- **`curl`** — a command-line tool that fetches a web page like a browser but prints the raw result. Built into Windows 10/11, macOS, and Linux.
- **Terminal / PowerShell** — the window where you type commands. On Windows: press `Start`, type **PowerShell**, press Enter.
- **Open redirect** — when a site can be tricked into bouncing a visitor to an attacker's website, which helps phishing scams look legitimate.
- **OTP / two-factor** — the one-time code you enter after your password. Here it's a 6-character code (shown in the console for this local setup; normally emailed).
- **IDOR / object-ID browsing** — changing a number in a web address (e.g. `/Details/37` → `/Details/38`) to view a record you weren't shown. It's only a *bug* if you were not supposed to see that record.
- **Least-privilege** — the principle that each account should be able to do only what its job needs, and nothing more.
- **HSTS / CSP / anti-forgery token** — security headers/values explained in the findings where they come up.

> **How to run any command below:** open **PowerShell**, copy a line from a gray box, paste it (right-click pastes), press **Enter**. If your site isn't on port `5170`, change `5170` to your port.

---

## Access-control verification (RESOLVED — matches intended role, no bug)

In the first pass I flagged two items as "needs your decision": a reviewer being able to (A) open any permit/license by ID, and (B) reach create/edit screens. You confirmed the intended role: **full CRUD on the three core modules (Permits, Licenses, Financials), read-only on Compliance.** I re-tested against that rule. **Both are now closed, and the read-only boundary passed a direct-bypass test.**

### A & B — Full CRUD on core modules → working as designed ✅
Reading any permit/license record (`/Permits/Details/1`, `/2`, `/100`…) and reaching `/Permits/Create`, `/Licenses/Create`, `/Permits/Edit/37` is **expected** for a role that holds full CRUD on those modules. These are not bugs. No action needed.

### Compliance read-only is correctly enforced — server-side ✅
This was the important one. A weak app would hide the Compliance "edit" buttons but still accept a direct write request. SMOG does **not** have that flaw. I verified the boundary from three angles:

1. **UI:** the Compliance page shows no create/edit/delete/resolve controls — only read and filter actions.
2. **Create screen:** `GET /Compliance/Create` → redirects to **`/Account/AccessDenied`** (blocked), whereas the core module's `GET /Permits/Create` loads normally (`200`). So the rule is applied per-module.
3. **Direct write bypass attempt (the real test):** I sent a `POST` straight to the Compliance write action, skipping the UI entirely:
   ```
   POST /Compliance/Resolve   (and /Compliance/Resolve/999999)
   → 302 redirect to /Account/AccessDenied
   ```
   The server rejected it **before** doing anything — authorization is enforced on the **action itself**, not just the page. I used a non-existent record ID (`999999`) so that even if the check had been missing, no real compliance record could have changed. Every other Compliance write verb I probed (`Edit`, `Update`, `Delete`, `Dismiss`, `Close`, `Reopen`, `Save`) returned `404` — those actions don't exist at all.

**Conclusion:** the reviewer cannot create, edit, resolve, or delete Compliance records by any route I could find — UI or direct request. The read-only intent is correctly and safely implemented. **No action needed.**

**How you can re-verify it yourself (while logged in as reviewer):**
```powershell
# Should redirect to an "Access Denied" page, NOT load a form:
# In a browser, visit:  http://localhost:5170/Compliance/Create
```

---

## Minor / informational findings

### Finding C — JSON API returns the wrong content-type
**Severity: Informational**

The API endpoints `/api/permits` and `/api/licenses` return JSON data but label it `Content-Type: text/html` instead of `application/json`. On its own this is a correctness nit; the usual risk (a browser "sniffing" HTML out of it) is **already blocked** because the response also carries `X-Content-Type-Options: nosniff`. Tidy it up when convenient by returning proper `application/json`.

Reproduce (while logged in):
```powershell
curl.exe -s -I "http://localhost:5170/api/permits" | Select-String "Content-Type"
```

### Finding D — No HSTS header (confirm on the real HTTPS site)
**Severity: Informational on localhost**

HSTS tells browsers "only ever use secure HTTPS for this site." It is (correctly) **not** sent over plain `http://localhost`, so its absence here is expected. **Action: confirm it IS present on the production HTTPS deployment.**
```powershell
curl.exe -s -I https://your-production-site/Account/Login | Select-String "Strict-Transport-Security"
```
Fix (in `Program.cs`): enable `app.UseHsts();` and `app.UseHttpsRedirection();` outside Development.

### Finding E — Cookie `Secure` flag (confirm on HTTPS)
**Severity: Informational on localhost**

Your cookies already use the two flags that matter most locally — `HttpOnly` (JavaScript can't read them) and `SameSite=Strict` (not sent from other sites). The `Secure` flag ("HTTPS only") is absent, but that's **expected on `http://localhost`**. **Action: confirm `Secure` appears on the production HTTPS site.**
```powershell
curl.exe -s -I https://your-production-site/Account/Login | Select-String "Set-Cookie"
```
Fix: `o.Secure = CookieSecurePolicy.Always;` in `CookiePolicyOptions`.

### Finding F — Content-Security-Policy allows inline styles
**Severity: Low (hardening)**

Your CSP is strong — scripts are locked to your own site (`script-src 'self'`). The one soft spot is `style-src 'self' 'unsafe-inline'`, which permits inline CSS. Not exploitable on its own; tightening it (move inline styles into `site.css`, or use nonces) is defense-in-depth.
```powershell
curl.exe -s -I "http://localhost:5170/Account/Login" | Select-String "Content-Security-Policy"
```

### Finding G — OTP page shows a partially-masked email
**Severity: Informational**

The two-factor page shows the destination as `r******@smog.gov` — the first letter and the domain. This is standard masking and reveals very little, but on a high-sensitivity government portal you may prefer to show no part of the address at all (e.g. "the email on file"). Minor, optional.

### Finding H — No `security.txt` file
**Severity: Informational**

`security.txt` is a small standard file telling researchers how to report vulnerabilities to you. Not a hole — good hygiene for a public-facing portal.
```powershell
curl.exe -s -o NUL -w "%{http_code}" "http://localhost:5170/.well-known/security.txt"   # 302 = missing
```
Fix: add `wwwroot/.well-known/security.txt` with a `Contact:` line, and allow that one path without login.

---

## What was tested and confirmed SAFE (the good news, in detail)

Show this to stakeholders as evidence the app is well-built.

1. **Open redirect — SAFE (now confirmed).** I logged in with `ReturnUrl=https://example.com/` carried through every step. After a successful two-factor verification the server redirected to `/` (its own home page) and **ignored the external address.** No phishing-redirect risk.

2. **Two-factor (OTP) cannot be skipped — SAFE.** With a session that had passed the password step but **not** the OTP step, every protected page (`/`, `/Permits`, `/Licenses`, dashboard) still redirected to login and the API returned `401`. Authenticated access is only granted after the code is entered.

3. **Logout invalidates the session server-side — SAFE.** After logging out, I replayed the exact session cookie that had worked moments earlier; the server rejected it (`302` to login; API `401`). Many ASP.NET cookie-auth apps fail this test — yours passes.

4. **API requires authentication — SAFE.** `/api/permits` and `/api/licenses` return `401` without a valid session and `200` with one. No unauthenticated data exposure. The data returned is business permit/license records (no obvious personal data such as SSNs or emails in the sample).

5. **Role-based access control (Compliance read-only) — ENFORCED SERVER-SIDE.** The reviewer's read-only restriction on the Compliance module holds even against a direct `POST` that bypasses the UI: `/Compliance/Create` and `/Compliance/Resolve` both return "Access Denied," while the same account's full-CRUD access to the core modules works as intended. The authorization check is on the action, not just the page — the strong pattern.

6. **Clickjacking — BLOCKED.** `X-Frame-Options: DENY` **and** CSP `frame-ancestors 'none'`.

7. **CSRF — BLOCKED everywhere.** Login, forgot-password, verify, and logout all require a valid `__RequestVerificationToken`; submitting without it returns `400`.

8. **Reflected XSS via `ReturnUrl` — SAFE.** Injected `"><script>…</script>` came back safely escaped.

9. **Username enumeration — SAFE** on both login (generic "incorrect, or temporarily locked") and forgot-password ("if the account is eligible…"), so attackers can't harvest valid usernames.

10. **Account lockout / brute-force protection — PRESENT.** The login locks after several failed attempts (I triggered the generic lockout messaging during testing).

11. **Strong password policy — PRESENT.** Reset requires at least 12 characters.

12. **No information disclosure — CONFIRMED.** `/appsettings.json`, `/web.config`, `/.env`, `/.git/config`, `/elmah.axd`, `/trace.axd`, `/swagger` all redirect to login — nothing served.

13. **No verbose errors — CONFIRMED.** Malformed/garbage input returns a clean `400` with no stack trace or framework internals.

14. **No version/tech leakage — CONFIRMED.** No `Server`, `X-Powered-By`, or `X-AspNet-Version` headers.

15. **Good caching hygiene — CONFIRMED.** Sensitive pages send `Cache-Control: no-cache, no-store`.

---

## Suggested priority order

> Access control (the old Findings A & B) is **resolved** — the reviewer role is enforced correctly, including Compliance read-only. Nothing security-critical remains. The list below is all low/optional.

1. **Findings D & E** — confirm HSTS and cookie `Secure` on the production HTTPS site.
2. **Finding C & F** — JSON content-type and CSP tightening, when convenient.
3. **Findings G & H** — optional polish.

---

## How this report was produced (so you can re-run it)

1. Installed the Claude-BugHunter bundle: `powershell -ExecutionPolicy Bypass -File .\scripts\install.ps1`
2. Classified the target to pick relevant attack skills: `python cbh\cli.py classify "http://localhost:5170/Account/Login?ReturnUrl=%2F"`
3. Ran safe, non-destructive `curl` probes against the login, forgot-password, two-factor, and logout flows.
4. Logged in with the supplied reviewer account (OTP from the console) and performed a **read-only** pass over the authenticated dashboard and JSON API. No records were created, edited, or deleted.

> **Note on honesty:** Findings A and B are **not confirmed bugs** — they depend on your intended role permissions, which only you can confirm. For Finding B I deliberately did **not** submit any create/edit form, so I verified the screens are *reachable* but not that a write actually succeeds for this role; confirm that by testing the form submission with your intended read-only role. Findings D and E are *expected* on `http://localhost` and are reminders to check production HTTPS.

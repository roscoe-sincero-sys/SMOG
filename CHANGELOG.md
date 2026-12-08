# Changelog

All notable changes to SMOG are recorded in this file.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and SMOG uses
[Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [0.10.0] - 2026-12-08

The first versioned release.

### Added

- **Version number** shown next to "SMOG" at the top of the side menu. It comes from `<Version>` in
  `src/Smog.Web/Smog.Web.csproj`.
- **Permits:** search, details with tabs (bonds, annual reports, blast records, violations, workflow history),
  create and edit, workflow steps with pause and restart, follow-up applications, and permit terms with renewal
  history and automatic expiry.
- **Licenses:** search, details, create, edit, renewal, and workflow steps.
- **Financials & Bonds:** bond management and a fee receipt ledger, with receipts linked to permits and licenses.
- **Compliance & Enforcement:** notices of violation and their resolution.
- **Reports and map:** summary reports and a map of sites, with a table alternative.
- **Dashboard, global search, recent records, and a live Data Dictionary** read from the database's
  `MS_Description` properties.
- **Sign-in:** user ID and password plus a 6-character one-time code sent by e-mail, account lockout, rate
  limits, and self-service password reset.
- **Roles and permissions:** table-driven roles with per-module Read, Create, Update and Delete, sensitive-action
  permissions, and county jurisdiction. Enforced in the web app, in stored procedures, and by SQL Server
  row-level security.
- **Users:** account management, password setting, and server-side sessions that end at once on sign-out,
  password change, or a change to the account.
- **Audit log:** one record per request plus semantic events, an unusual-activity report, e-mailed security
  alerts, an encrypted spool for events during database outages, and optional SQL Server Audit.
- **SSN protection:** AES-256-GCM encryption in the application, masked display, and audited, rate-limited reveal.
- **Database change notices:** a database signature check, the notification bell, and notification history.
- **Trusted ingress:** forwarded-header handling for Cloudflare and known proxies.
- **Database:** SQL Server 2022 scripts with a re-runnable `deploy.ps1`, DDL change logging, and procedure
  execution logging.
- **Demo database** generator (`src/demo`) with staff accounts and realistic records.
- **Tests:** xUnit tests for security, RBAC, audit logging, session timing, trusted ingress, and workflow timing.
- **Tutorial video** with captions and chapters (`tutorial/`).
- **License:** Apache License 2.0 (`LICENSE`).
- **Documentation:** security review, deployment secrets guides, and security checklists (`docs/`).

[Unreleased]: https://github.com/roscoe-sincero-sys/SMOG/compare/v0.10.0...HEAD
[0.10.0]: https://github.com/roscoe-sincero-sys/SMOG/releases/tag/v0.10.0

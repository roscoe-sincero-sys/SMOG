# SMOG

**Surface Mining, Oil & Gas System** — a licensure and permit system for surface mining, oil and gas regulation.

![Version](https://img.shields.io/badge/version-0.10.0-blue)
![.NET](https://img.shields.io/badge/.NET-9-512BD4)
![SQL Server](https://img.shields.io/badge/SQL%20Server-2022-CC2927)
![Angular](https://img.shields.io/badge/Angular-22-DD0031)
![License](https://img.shields.io/badge/license-Apache%202.0-green)

SMOG tracks mining licenses and permits from application to expiry: the bonds that secure them, the fees paid,
annual reports, blast records, and notices of violation. It is built for a state regulator's staff, with
role-based access by module and county, two-step sign-in, and a full audit trail.

## Features

- **Permits and licenses** — search, details, applications, renewals, follow-up applications, and a workflow with
  steps, pauses, and history.
- **Financials & Bonds** — bonds and a fee receipt ledger linked to permits and licenses.
- **Compliance & Enforcement** — notices of violation and their resolution.
- **Reports and map** — summary reports and a site map, with a table alternative.
- **Data Dictionary** — read live from the database's column descriptions.
- **Security** — password plus e-mailed one-time code, lockout and rate limits, server-side sessions,
  role-based access enforced in the app, in stored procedures, and by SQL Server row-level security, and encrypted
  SSNs with audited reveal.
- **Audit log** — every request and significant action recorded, an unusual-activity report, and e-mailed alerts.
- **Accessibility** — U.S. Web Design System styling, built to WCAG 2.2 AA.

## Technology

| Layer | Technology |
|---|---|
| Web | ASP.NET Core 9 MVC, Razor views, htmx |
| Data-heavy grids | Angular 22 islands inside Razor pages |
| Styling | U.S. Web Design System (USWDS) 3 |
| Data access | Dapper and stored procedures |
| Database | SQL Server 2022, with row-level security |
| Tests | xUnit |

## Repository layout

```
.
├── src/
│   ├── Smog.sln
│   ├── Smog.Web/        ASP.NET Core 9 MVC app
│   │   └── ClientApp/   Angular client for the grids
│   ├── Smog.Tests/      xUnit tests
│   ├── database/        SQL Server 2022 scripts and deploy.ps1
│   └── demo/            Demo database generator
├── docs/                Security guides, checklists, and deployment secrets guides
├── tutorial/            Narrated tutorial video, captions, and the scripts that make it
├── CHANGELOG.md
└── README.md
```

## Getting started

### Prerequisites

- [.NET 9 SDK](https://dotnet.microsoft.com/download/dotnet/9.0)
- [Node.js](https://nodejs.org/) 20 or later
- SQL Server 2022 and `sqlcmd`
- PowerShell

### 1. Create the database

For an empty database:

```powershell
cd src\database
.\deploy.ps1 -Server '.\SQLEXPRESS' -Database SMOG -AppLogin smog_app -AppPassword (Read-Host -AsSecureString)
```

Or, for a demo database full of realistic records and staff accounts:

```powershell
cd src\demo
.\New-DemoDatabase.ps1 -Server '.\SQLEXPRESS'      # creates SMOG_Demo
```

The demo accounts' passwords are saved only on your machine, in `src\Smog.Web\App_Data\Demo-sign-ins.json`.
See [src/demo/README.md](src/demo/README.md).

### 2. Point the app at the database

Keep the password out of files by using a user secret:

```powershell
cd src\Smog.Web
dotnet user-secrets set ConnectionStrings:Smog "Server=.\SQLEXPRESS;Database=SMOG;User ID=smog_app;Password=...;TrustServerCertificate=true"
```

### 3. Run

```powershell
dotnet run --launch-profile http      # http://localhost:5170
```

The first Debug build installs and builds the Angular client. In Development, sign-in and password reset codes are
written to the console log, so you do not need a mail server.

### Tests

```powershell
cd src
dotnet test
```

## Configuration

Production secrets — the connection string, the one-time-code key, the SSN encryption key, and SMTP settings —
come from environment variables or a key vault, never from `appsettings.json`. The keys in
`appsettings.Development.json` are for local demo data only.

See:

- [src/README.md](src/README.md) — full configuration reference, requirements traceability, and design decisions
- [docs/user-secrets.md](docs/user-secrets.md) — secrets on a developer's computer
- [docs/server-passwords.md](docs/server-passwords.md) — secrets on UAT and production servers
- [src/SECURITY-REVIEW.md](src/SECURITY-REVIEW.md) — security review, findings, and deployment actions

## Tutorial

[tutorial/SMOG-Tutorial.mp4](tutorial/SMOG-Tutorial.mp4) is a 7½-minute narrated walk-through with captions.
See [tutorial/README.md](tutorial/README.md) for chapters.

## Versioning

SMOG uses [Semantic Versioning](https://semver.org/). The version is set in `src/Smog.Web/Smog.Web.csproj` and is
shown next to the name at the top of the side menu. Changes are listed in [CHANGELOG.md](CHANGELOG.md).

## License

Copyright 2026 Roscoe Sincero.

SMOG is licensed under the [Apache License, Version 2.0](LICENSE). Third-party libraries in the project, such as
USWDS, Leaflet, htmx and Angular, keep their own licenses.

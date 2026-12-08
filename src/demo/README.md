# The SMOG demo database

This folder builds a **demo copy of SMOG** that looks like a real, busy registry. It has eight staff accounts,
500 mining licenses, and the permits, bonds, fees, annual reports, blast records and violation notices that go
with them. Use it to show SMOG to people, to try out screens, and to test with realistic amounts of data.

It replaces the old setup, where the web app added four test accounts and a handful of records the first time it
started. The web app no longer adds anything by itself. You build the demo database once, on purpose, with one command.

> **Everything in it is made up.** The companies, people, addresses, sites, Social Security numbers and dollar
> amounts are invented. Never run this against a database that holds real records. The script refuses to fill a
> database that already has users, licenses or permits in it.

---

## 1. Build it

You need: the .NET 9 SDK, SQL Server 2022 with `sqlcmd`, and a Windows sign-in that can create databases on that
server.

Open PowerShell and run:

```powershell
cd src\demo
.\New-DemoDatabase.ps1 -Server '.\PORTAL'
```

It takes about a minute. It does four things, in this order:

1. **Makes a new, empty database** called `SMOG_Demo`. If `SMOG_Demo` already exists, it stops and tells you. To
   throw the old one away and build it again, add `-Recreate`:
   ```powershell
   .\New-DemoDatabase.ps1 -Server '.\PORTAL' -Recreate
   ```
2. **Puts every SMOG table, view and procedure in it**, using `src\database\deploy.ps1`, exactly as a real server
   would get them.
3. **Runs the seeder** (`Smog.DemoSeed`, the small program in this folder). It creates the accounts and roles, then
   loads all the records.
4. **Prints a summary**: how many records of each kind and status it made, where the passwords were saved, and how
   to point SMOG at the new database.

Other options:

| Option | What it does | Default |
|---|---|---|
| `-Database` | The name of the database to build | `SMOG_Demo` |
| `-Recreate` | Drop the database first if it exists | off |
| `-AppLogin` | The SQL login the web app uses | `smog_app` |
| `-AppPassword` | Only needed the very first time, if the `smog_app` login does not exist on the server yet. Type it with `(Read-Host -AsSecureString)` | not needed |
| `-Seed` | A number that decides the "random" choices. The same number gives the same records every time | `20261207` |

Your other databases (`SMOG`, `SMOG_Scenario1` and so on) are not touched.

## 2. Use it

1. **Point SMOG at the demo database.** From `src\Smog.Web`, save the connection string as a user secret (see
   [docs/user-secrets.md](../../docs/user-secrets.md)). Put the real `smog_app` password where it says
   `<the smog_app password>`:
   ```powershell
   cd src\Smog.Web
   dotnet user-secrets set ConnectionStrings:Smog "Server=.\PORTAL;Database=SMOG_Demo;User ID=smog_app;Password=<the smog_app password>;TrustServerCertificate=true;Application Name=SMOG Web"
   ```
2. **Stop the "database changed" warning.** Every database build has its own signature. The script prints it at the
   end (a line like `set "DatabaseSignature": "8AFC1F004B744093C569"`). Copy that value into `DatabaseSignature` in
   `src\Smog.Web\appsettings.json`. If you skip this, SMOG still works but shows a warning banner.
3. **Start SMOG** and sign in:
   ```powershell
   dotnet run --launch-profile http        # then open http://localhost:5170
   ```

### Where the passwords are

Each account gets a long random password, made fresh every time you build. They are saved in
**`src\Smog.Web\App_Data\Demo-sign-ins.json`** on your computer, and nowhere else. They are never written into any
file that gets shared. Open that file to sign in. If you lose it, just build the demo again.

After the password, SMOG asks for a one-time sign-in code. In Development, the code is **not e-mailed**: it is printed
in the window where SMOG is running. Look there for it.

---

## 3. The people

Everyone signs in with their user name. All addresses end in `@smog.gov`.

| User name | Name | Job title | Role | What they can do |
|---|---|---|---|---|
| `rsincero` | Roscoe Sincero | IT Lead Developer | Administrator | Everything, including users and roles |
| `mstrata` | Morgan Strata | IT Business Analysis | Administrator | Everything, including users and roles |
| `cridge` | Casey Ridge | IT Project Manager | Administrator | Everything, including users and roles |
| `dbedrock` | Dana Bedrock | Division Chief | Program Manager | All record work, approvals, users, audit log |
| `eslate` | Ellis Slate | Program Administrator | Program Manager | All record work, approvals, users, audit log |
| `supervisor` | Supervisor | Supervisor | Supervisor | All record work and approvals |
| `reviewer` | Reviewer | Permit Writer | **Permit** | Add, change and delete permits, licenses and financial records. Look at (but not change) compliance and enforcement records |
| `inspector` | Inspector | Inspector | **Inspector** | Add, change and delete financial and compliance records. Look at (but not change) permits and licenses |

Administrator, Program Manager and Supervisor are SMOG's built-in roles. **Permit** and **Inspector** are new roles
the seeder makes, the same way an administrator would on the Roles screen. You can open them there to see exactly
which "legos" they have. All eight people can see every county.

The first account (`rsincero`) is made first, because SMOG lets the very first account be created without anyone
signed in. Everything after that, including the two new roles, is done *as* `rsincero`, so the usual permission rules
are checked.

The people also show up in the records. For example, `supervisor`, `eslate` and `dbedrock` approve permits;
`dbedrock` and `eslate` approve licenses; `reviewer` enters fees, bonds, reports and blasts; `inspector` writes
the violation notices; and `eslate` terminates permits. The workflow history of each record shows who did what
and when.

---

## 4. The records

### Some words first

- A **license** lets a company (or a person working alone) mine in Maryland. It lasts **3 years** and is then renewed.
- A **permit** is for one mine **site**. It lasts **5 years** and is then renewed.
- Each renewal is its own record, a new **term**. When the renewal is issued, the old term becomes
  **Superseded** (for licenses, the old term shows as Expired with a link to the one that replaced it). So one site
  with two renewals has three permit records.
- **In progress** means the application is still moving through the steps (Submission, Staff Review, and so on) and
  has not been issued, denied or withdrawn. Some in-progress applications are **paused**, with a reason, the way staff
  pause one while they wait for something.

### Licenses: 500 records

| Kind | How many | What it looks like |
|---|---|---|
| **Active** (issued) | 235 | Today's license of a working company. Ends sometime in the next 3 years |
| **Superseded** | 140 | Older terms of those same companies, replaced by a renewal |
| **Expired** | 50 | Companies that stopped working. Their last license ran out between 3 months and 6½ years ago |
| **In progress** | 75 (15%) | 55 brand-new companies applying for their first license, and 20 renewals of an active license. They are spread across the four license steps, and about 1 in 5 is paused |

About 1 in 8 licensees is a **sole proprietor** (one person, no company). They have a Social Security number instead
of a federal tax ID. These numbers all start with **999**, which the Social Security Administration never gives out,
so they can never belong to a real person. They are stored encrypted, the same way SMOG stores real ones.

Companies have a federal tax ID that starts with `52-`. License numbers look like `SL-0101` and are handed out in the
order licenses reached the "Assign License #" step.

Every license application has a **$400 license fee** receipt, dated the day it came in. That includes every issued
term (active, superseded or expired) and the applications still in progress, because the fee is paid when applying.

### Permits: about 2,150 records

**Active companies** (the 235 with an active license) have **4 to 12 sites each**. Each site is one of these:

| What happened to the site | Share of sites |
|---|---|
| A new permit application, still in progress | about 27% |
| A new application that was **denied** or **withdrawn**, and so never issued | about 8% |
| Issued, and then one of the following happened to its latest term... | about 65% |
| &nbsp;&nbsp;• still **active** | 40% |
| &nbsp;&nbsp;• active, with a **renewal** application in progress | 19% |
| &nbsp;&nbsp;• active, with a **modification** or **transfer** application in progress | 8% |
| &nbsp;&nbsp;• a renewal was asked for but then denied or withdrawn | some |
| &nbsp;&nbsp;• **expired** | some |
| &nbsp;&nbsp;• **terminated** early | some |

An issued site has 1, 2 or 3 terms (older ones superseded), so a busy company can show more than 12 permit records even
though it has at most 12 sites.

**Expired companies** (the 50 whose license ran out) have **3 to 9 permits each, all expired**. A permit cannot
outlive its company's license.

Altogether, **about 25% of all permit records are applications still in progress**.

Other details that make the permits look real:

- **Two kinds of permit.** Most are surface mining permits (`SP`): sand and gravel pits, stone and limestone
  quarries, clay pits. Oil and gas well pads (`GO`) appear only in Garrett and Allegany counties, where Maryland's
  gas is.
- **Sites follow the map.** Busy mining counties get more sites, each site has a location near its county's center,
  and most of a company's sites are in its home county.
- **Permit numbers** look like `24-SP-0012`: the Maryland fiscal year (which starts on July 1) in which the permit
  reached the "FY ID Generation" step, the type, and a running number. A renewal keeps its site's number.
- **Expiring on its own.** Like SMOG's nightly job, an issued permit that ended more than 60 days ago, with no renewal
  in progress, is marked expired by the system (shown as `smog_app`, with the note "Permit term expired without a
  renewal in progress"). Some others were expired by hand by the reviewer.
- **Denied and withdrawn** applications have a reason in their history, from the person who decided.

### Everything that hangs off an issued permit

Each issued permit term (active, superseded, expired or terminated) has:

| Record | How many | Details |
|---|---|---|
| **Permit fee** | 1 per term (see below) | $750 for a new surface permit, $500 for a renewal, $250 for a modification or transfer, $2,500 for oil and gas. Receipt numbers look like `RCPT-2024-0042` |
| **Bond** | 1 per term | Surety bond, letter of credit, certificate of deposit or check. The amount is the acreage times the site's rate per acre ($1,250, $1,500 or $2,500), and never less than $5,000. Oil and gas: $25,000. Posted 1 to 4 weeks before the permit was issued |
| **Annual reports** | 1 for each year the term was in effect on December 31 | Tons mined, value, acres disturbed and reclaimed. Received early the next year. About 1 in 4 of last year's reports are still marked "Received" (not yet reviewed) |
| **Blast records** | 1 to 5 | Date and time, where in the mine, ground vibration at three monitors, and peak sound |

Bonds are **released** when the term is superseded, and for most terms that ended. A few active bonds have a
**replacement due** date in the next three months.

Applications that were never issued (in progress, denied or withdrawn) have no bond, annual report or blast record,
with two exceptions that match real life:

- **Every application has its fee**, even one still in progress, denied or withdrawn, because the fee is paid with
  the application. That is why this fiscal year's receipts are higher than earlier years: they include the fees of
  the open applications.
- **About two in three applications waiting for MDE approval have a pending bond** (status Pending, decision Under
  Review), since the bond is posted at that step. These are the "Bonds pending" on the dashboard.

### Notices of violation (NOVs)

About **15% of all permits** have **1 to 3 notices** each, roughly 600 to 700 in all. Each has a reason (for example, a
damaged sediment barrier, mining outside the permitted boundary, or blast vibration over the limit), a penalty from $250 to $10,000, and a due date. Most older
notices are **resolved**; recent ones are still **investigated**. Notice numbers look like `NV-MP-24-017`.

### Workflow history: about 18,000 events

Every license and permit has a full history: each step it moved through, who moved it, any pauses (with the reason)
and restarts, and how it ended. Events happen on work days, during office hours, Eastern time, and never in the future.

---

## 5. How it works (for developers)

| File | What it is |
|---|---|
| `New-DemoDatabase.ps1` | The one command. Creates the database, deploys SMOG, runs the seeder |
| `Smog.DemoSeed/Program.cs` | Creates the accounts and roles through SMOG's own procedures, runs the generator, saves the passwords file, prints the summary |
| `Smog.DemoSeed/Generator.cs` | Makes up all the records in memory. Every number and share in section 4 is a setting near the top of this file or next to the code that uses it |
| `Smog.DemoSeed/Loader.cs` | Writes the records to the database in one transaction |
| `Smog.DemoSeed/Model.cs` | One small class per table |

Some choices worth knowing:

- **Records are history, so they are loaded directly.** SMOG's save procedures stamp every change with *today's*
  date and the signed-in user. The demo needs records that were created years ago by different people, so the
  seeder writes them straight into the tables, with their original dates, using the Windows sign-in of whoever runs
  it. Every table rule (allowed values, links between tables, unique numbers) is still checked during the load. If
  any record broke a rule, nothing would be saved.
- **Accounts and roles are not loaded directly.** They go through SMOG's own procedures, so they behave exactly like
  accounts an administrator made.
- **The same seed gives the same demo.** Only "today" changes: the records are always arranged around the day you
  build, so the demo never looks out of date. Build it again later and expiry dates, "in progress" applications and
  annual reports all line up with the new date.
- **Number counters are brought up to date** at the end, so the next permit, license, receipt or notice someone
  creates in the demo continues from the last made-up one.
- **SSNs are encrypted with the key SMOG will use**: the seeder reads `appsettings.json`, `appsettings.Development.json`
  and your user secrets, just like SMOG does in Development. If you change `Security:PiiEncryptionKey` later, build
  the demo again.

To run only the seeder (for example, against a database you just deployed by hand), it must be empty:

```powershell
dotnet run --project src\demo\Smog.DemoSeed -- --server .\PORTAL --database SMOG_Demo
```

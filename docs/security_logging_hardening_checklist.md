# Security logging hardening checklist
## Incident reconstruction for an application that handles Social Security numbers

Use this checklist to harden existing logs across ASP.NET, IIS or the reverse proxy, SQL Server, background jobs, and monitoring. The goal is to reconstruct who accessed which records, when, through which path, and what the system disclosed or exported. Use opaque internal references so the evidence contains no SSNs. [OWASP][owasp] · [NIST][nist]

## Events and outcomes

| Area | Events and evidence to verify |
|---|---|
| Identity and recovery | Sign-in successes and failures, MFA and OTP outcomes, reset requests and completions, session issuance and revocation, account changes, and role or group changes. Use internal account IDs when known. |
| Sensitive reads and denials | Full-SSN reveals and disclosures through UI, API, reports, and integrations, plus SSN search use and denied access. Capture the internal record ID and whether disclosure was full, masked, or none. |
| Sensitive changes | Creation, change, or deletion of an SSN field. Record the action and record ID. Exclude the old and new values. |
| Exports and downloads | Request, approval where applicable, generation, failure or cancellation, observed download, and integration delivery. Capture export ID, record count, data classification, and scope. Preserve a restricted manifest of internal record IDs if exact exposure must be reconstructed. |
| Privileged and service activity | Admin actions, impersonation, support or vendor access, service jobs, and direct database access. Capture the initiating actor and the effective identity. |
| Security and audit changes | Authorization denials, rate-limit and WAF decisions, security policy changes, audit configuration changes, and access to or export of audit data. |
| Logging health | Heartbeats, failed writes, buffer overflow, delivery backlog, dropped-event counts, time drift, and quota or retention failures. Use an independent alert channel where possible. |

- [ ] Distinguish a request, denial, server response, export generation, and observed download. A server response establishes what the server sent when instrumentation captures that outcome. It cannot establish that a person read it.
- [ ] Correlate requests, background jobs, and delivery. Identify the dataset, disclosure category, record count, and approved receiving account or integration where applicable.

## Fields and correlation

- [ ] Use structured, versioned events. Include unique event ID and type, UTC occurrence time, ingestion time, application and environment, route template or operation, outcome and reason code, actor ID and type, target type and opaque record ID, organization ID where relevant, and request or trace ID.
- [ ] Add non-secret session correlation ID, export or job ID, effective identity, disclosure category, and result counts where relevant. Capture IP addresses or user agents where approved and needed. Derive client addresses through trusted proxy settings.
- [ ] Correlate IIS or proxy, app, and job events. Propagate a validated or server-issued request ID where supported, and keep an initiating ID when a background job starts a new trace. Verify clock synchronization across sources.
- [ ] Configure SQL Server Audit for direct sensitive access where appropriate. Review coverage for relevant reads and writes, permission changes, privileged access, and audit configuration changes. Inspect actual audit records for literal SSNs and captured SQL parameters. Where SQL Server sees a shared app identity, use app audit events to identify the end user. [Microsoft][sql]

## Keep sensitive data out of every sink

- [ ] Allowlist fields at the source. Exclude full and partial SSNs, hashes of SSNs, passwords, OTPs, cookies, tokens, authorization headers, reset URLs, and session secrets. Use an opaque record ID for correlation.
- [ ] Review application logs, IIS and proxy access logs, WAF events, ASP.NET HTTP logging, APM, exceptions, SQL diagnostics, report jobs, SIEM copies, and support or failure queues. Check body capture, query strings, full URLs, exception text, SQL parameter capture, and diagnostic exports. [Microsoft][http]
- [ ] Treat user-controlled fields as untrusted. Use structured logging, length limits, and safe rendering in log viewers. Verify user input cannot be mistaken for a separate event. Prefer stable reason codes to request content.
- [ ] Use approved synthetic values in staging. Exercise success, denial, validation failure, exceptions, and export paths. Confirm expected events reach the right sinks and sensitive values appear in none of them.

## Protect logs and verify delivery

- [ ] Centralize security events in a protected store. Limit application identities to submitting events where possible. Separate audit administration from app administration, enforce least privilege, and log access, exports, and configuration changes in the audit store.
- [ ] Use encrypted transport and storage, controlled retention, and append-only or immutable storage where supported. Monitor completeness and integrity. Verify an authorized investigator can retrieve and restore records.
- [ ] Test collector outages, retries, buffer saturation, and recovery. Check durable buffering, deduplication by event ID, and alerting on gaps. Agree which sensitive actions, such as full-SSN bulk exports, pause if their required audit event cannot be durably recorded.
- [ ] Agree with security, privacy, and records-management owners on retention, authorized access, and incident preservation. Verify the team can preserve scoped records while routine deletion continues elsewhere.

## Rehearse incident reconstruction

- [ ] Verify alerts reach a designated responder for unusual full-SSN reveals, bulk exports or downloads, a role grant followed by sensitive access, unexpected direct SQL access, and logging outages. Assign an owner and response expectation per alert.
- [ ] In staging, use synthetic records to sign in, reveal and change an SSN, request and retrieve an export, encounter an authorization denial, and revoke access. Include a direct SQL read by an approved test identity if applicable.
- [ ] Have a second reviewer reconstruct the actor, effective role, time window, affected internal record IDs, and which events show disclosure or an observed download. Identify gaps and confirm a logging interruption can be detected and its scope determined.
- [ ] Exercise evidence preservation. Export scoped originals into the approved incident repository. Record the source, timestamps and offsets, scope, file hashes, and handling history. Restrict access and keep originals available.

**Acceptance:** The team can reconstruct full-value disclosures and bulk downloads, identify which records were involved, detect missing events, and preserve evidence without copying SSNs into logs.

[owasp]: https://cheatsheetseries.owasp.org/cheatsheets/Logging_Cheat_Sheet
[sql]: https://learn.microsoft.com/en-us/sql/relational-databases/security/sql-server-security-best-practices?view=sql-server-ver17#auditing-and-reporting
[http]: https://learn.microsoft.com/aspnet/core/fundamentals/http-logging/
[nist]: https://csrc.nist.gov/pubs/sp/800/61/r3/final

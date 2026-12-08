import { ChangeDetectionStrategy, Component, ElementRef, OnInit, inject } from '@angular/core';
import { Column, DataGrid } from './grid/data-grid';
import { GridFilter, GridFilters } from './grid/grid-filters';
import { GridStore, Option, easternTime, money, parseOptions, usDate } from './grid/grid-store';

// ------------------------------------------------------------------------------------------------------------------
// Row shapes (camelCase JSON from /api/*)
// ------------------------------------------------------------------------------------------------------------------
interface PermitRow {
  permitId: number; permitNumber: string | null; commonName: string; permitTypeCode: string; countyName: string;
  licenseId: number | null; licenseNumber: string | null; statusCode: string; statusName: string; expirationDate: string | null;
  reviewerName: string | null;
  actualEndDate: string | null; applicationTypeCode: string;
}
interface LicenseRow {
  licenseId: number; licenseNumber: string | null; companyName: string; controlNumber: number | null;
  statusCode: string; statusName: string; applicationDate: string; lastActionDate: string | null;
  applicationTypeCode: string;
}
interface BondRow {
  bondId: number; bondNumber: string; permitId: number; permitNumber: string | null; commonName: string; issuedBy: string;
  countyName: string;
  bondAmount: number; bondTypeCode: string; actionTypeCode: string; issueDate: string; bondStatusCode: string;
  decisionCode: string; replacementDueDate: string | null;
}
interface ActivityRow {
  userActivityId: number; occurredUtc: string; userName: string | null; sessionId: string | null; eventType: string;
  httpMethod: string | null; requestPath: string | null; entityType: string | null; entityKey: string | null;
  statusCode: number | null; durationMs: number | null; ipAddress: string | null; proxyIpAddress: string | null;
  outcome: string | null; details: string | null;
  correlationId: string | null; actorType: string | null; routeTemplate: string | null; reasonCode: string | null;
  disclosure: string | null; resultCount: number | null; hostName: string | null;
}

const PERMIT_TYPES: Option[] = [{ value: 'SP', label: 'Surface Mine' }, { value: 'GO', label: 'Oil & Gas' }];
const APPLICATION_NAMES: Record<string, string> = { NEW: 'New', RENEWAL: 'Renewal', TRANSFER: 'Transfer', MODIFICATION: 'Modification' };
const BOND_TYPES: Record<string, string> = { SB: 'Surety bond', CH: 'Check', LC: 'Letter of credit', CD: 'Certificate of deposit' };

const EXPIRATION: Option[] = [
  { value: '15', label: 'Next 15 days' },
  { value: '30', label: 'Next 30 days' }, { value: '90', label: 'Next 90 days' },
  { value: '180', label: 'Next 180 days' }, { value: '-1', label: 'Expired' },
];

// ------------------------------------------------------------------------------------------------------------------
// Permits
// ------------------------------------------------------------------------------------------------------------------
@Component({
  selector: 'smog-permit-grid',
  changeDetection: ChangeDetectionStrategy.OnPush,
  imports: [DataGrid, GridFilters],
  template: `
    <smog-grid-filters prefix="permit" label="Find permits" [fields]="fields" [moreFields]="moreFields"
                       [values]="store.filters()" (changed)="store.setFilters($event)" />
    @if (store.error(); as err) { <div class="usa-alert usa-alert--error usa-alert--slim" role="alert"><div class="usa-alert__body"><p class="usa-alert__text">{{ err }}</p></div></div> }
    <smog-data-grid caption="Permits" [columns]="columns" [rows]="store.rows()" [total]="store.total()" [page]="store.page()"
                    [pageSize]="store.pageSize" [sortBy]="store.sortBy()" [sortDesc]="store.sortDesc()" [loading]="store.loading()"
                    (sortChange)="store.setSort($event.sortBy, $event.desc)" (pageChange)="store.setPage($event)" />
  `,
})
export class PermitGrid implements OnInit {
  private readonly data = (inject(ElementRef).nativeElement as HTMLElement).dataset;
  readonly store = new GridStore<PermitRow>(this.data['api'] ?? '/api/permits', 25, 'commonName');
  readonly fields: GridFilter[] = [
    { name: 'q', label: 'Search permits', type: 'search', hint: 'Site, licensee, permit, NPDES or license number', maxLength: 100 },
    { name: 'status', label: 'Permit status', allLabel: 'All statuses', options: parseOptions(this.data['statuses']) },
    { name: 'type', label: 'Permit type', allLabel: 'All permit types', options: PERMIT_TYPES },
    { name: 'expiration', label: 'Permit expiration', allLabel: 'Any expiration date', options: EXPIRATION },
  ];
  readonly moreFields: GridFilter[] = [
    { name: 'recordView', label: 'Record view', allLabel: 'Applications and terms',
      options: [{ value: 'applications', label: 'Applications' }, { value: 'terms', label: 'Issued terms' }] },
    { name: 'countyId', label: 'County', allLabel: 'All available counties', options: parseOptions(this.data['counties']) },
    { name: 'reviewerId', label: 'Assigned reviewer', allLabel: 'Any assignment', options: parseOptions(this.data['reviewers']) },
  ];
  private readonly detail = this.data['detailUrl'] ?? '/Permits/Details/';

  readonly columns: Column<PermitRow>[] = [
    { key: 'name', label: 'Common name', sortKey: 'commonName', value: r => r.commonName, link: r => this.detail + r.permitId, rowHeader: true },
    { key: 'number', label: 'Permit number', sortKey: 'permitNumber', value: r => r.permitNumber ?? 'Pending', mono: true },
    { key: 'type', label: 'Type', value: r => PERMIT_TYPES.find(t => t.value === r.permitTypeCode)?.label ?? r.permitTypeCode },
    { key: 'application', label: 'Application', value: r => APPLICATION_NAMES[r.applicationTypeCode] ?? 'New' },
    { key: 'county', label: 'County', sortKey: 'countyName', value: r => r.countyName },
    { key: 'reviewer', label: 'Reviewer', value: r => r.reviewerName ?? 'Unassigned' },
    { key: 'license', label: 'License', sortKey: 'licenseNumber', value: r => r.licenseNumber ?? (r.licenseId ? 'Pending' : null),
      link: r => (r.licenseId ? '/Licenses/Details/' + r.licenseId : null), mono: true },
    { key: 'status', label: 'Status', sortKey: 'status', value: r => r.statusName, statusCode: r => r.statusCode.toLowerCase() },
    { key: 'expires', label: 'Term end', sortKey: 'expirationDate', value: r => usDate(r.actualEndDate ?? r.expirationDate) },
  ];

  ngOnInit(): void { this.store.start([...this.fields, ...this.moreFields]); }
}

// ------------------------------------------------------------------------------------------------------------------
// Licenses
// ------------------------------------------------------------------------------------------------------------------
@Component({
  selector: 'smog-license-grid',
  changeDetection: ChangeDetectionStrategy.OnPush,
  imports: [DataGrid, GridFilters],
  template: `
    <smog-grid-filters prefix="license" label="Find licenses" [fields]="fields"
                       [values]="store.filters()" (changed)="store.setFilters($event)" />
    @if (store.error(); as err) { <div class="usa-alert usa-alert--error usa-alert--slim" role="alert"><div class="usa-alert__body"><p class="usa-alert__text">{{ err }}</p></div></div> }
    <smog-data-grid caption="Licenses" [columns]="columns" [rows]="store.rows()" [total]="store.total()" [page]="store.page()"
                    [pageSize]="store.pageSize" [sortBy]="store.sortBy()" [sortDesc]="store.sortDesc()" [loading]="store.loading()"
                    (sortChange)="store.setSort($event.sortBy, $event.desc)" (pageChange)="store.setPage($event)" />
  `,
})
export class LicenseGrid implements OnInit {
  private readonly data = (inject(ElementRef).nativeElement as HTMLElement).dataset;
  readonly store = new GridStore<LicenseRow>(this.data['api'] ?? '/api/licenses', 25, 'companyName');
  readonly fields: GridFilter[] = [
    { name: 'q', label: 'Search licenses', type: 'search', hint: 'Company, license number or control number', maxLength: 100 },
    { name: 'status', label: 'License status', allLabel: 'All statuses', options: parseOptions(this.data['statuses']) },
    { name: 'appliedFrom', label: 'Applied on or after', type: 'date' },
    { name: 'appliedThrough', label: 'Applied through', type: 'date' },
  ];
  private readonly detail = this.data['detailUrl'] ?? '/Licenses/Details/';

  readonly columns: Column<LicenseRow>[] = [
    { key: 'company', label: 'Company', sortKey: 'companyName', value: r => r.companyName, link: r => this.detail + r.licenseId, rowHeader: true },
    { key: 'number', label: 'License number', sortKey: 'licenseNumber', value: r => r.licenseNumber ?? 'Pending', mono: true },
    { key: 'control', label: 'Control number', sortKey: 'controlNumber', value: r => r.controlNumber, mono: true },
    { key: 'status', label: 'Status', sortKey: 'status', value: r => r.statusName, statusCode: r => r.statusCode.toLowerCase() },
    { key: 'application', label: 'Application', value: r => APPLICATION_NAMES[r.applicationTypeCode] ?? 'New' },
    { key: 'applied', label: 'Application date', sortKey: 'applicationDate', value: r => usDate(r.applicationDate) },
    { key: 'last', label: 'Last action', sortKey: 'lastActionDate', value: r => usDate(r.lastActionDate) },
  ];

  ngOnInit(): void { this.store.start(this.fields); }
}

// ------------------------------------------------------------------------------------------------------------------
// Bonds
// ------------------------------------------------------------------------------------------------------------------
@Component({
  selector: 'smog-bond-grid',
  changeDetection: ChangeDetectionStrategy.OnPush,
  imports: [DataGrid, GridFilters],
  template: `
    <smog-grid-filters prefix="bond" label="Find bonds" [fields]="fields" [moreFields]="moreFields"
                       [values]="store.filters()" (changed)="store.setFilters($event)" />
    @if (store.error(); as err) { <div class="usa-alert usa-alert--error usa-alert--slim" role="alert"><div class="usa-alert__body"><p class="usa-alert__text">{{ err }}</p></div></div> }
    <smog-data-grid caption="Bond coverage register" [columns]="columns" [rows]="store.rows()" [total]="store.total()" [page]="store.page()"
                    [pageSize]="store.pageSize" [sortBy]="store.sortBy()" [sortDesc]="store.sortDesc()" [loading]="store.loading()"
                    (sortChange)="store.setSort($event.sortBy, $event.desc)" (pageChange)="store.setPage($event)" />
  `,
})
export class BondGrid implements OnInit {
  private readonly data = (inject(ElementRef).nativeElement as HTMLElement).dataset;
  readonly store = new GridStore<BondRow>(this.data['api'] ?? '/api/bonds', 25, 'issueDate', true);
  readonly fields: GridFilter[] = [
    { name: 'q', label: 'Search bonds', type: 'search', hint: 'Bond number, issuer, site or permit number', maxLength: 100 },
    { name: 'status', label: 'Bond status', allLabel: 'All statuses', options: [
      { value: 'PENDING', label: 'Pending' }, { value: 'ISSUED', label: 'Issued' }, { value: 'RELEASED', label: 'Released' },
    ] },
    { name: 'bondType', label: 'Bond type', allLabel: 'All bond types',
      options: Object.entries(BOND_TYPES).map(([value, label]) => ({ value, label })) },
    { name: 'decision', label: 'Decision', allLabel: 'All decisions', options: [
      { value: 'UNDER REVIEW', label: 'Under review' }, { value: 'APPROVED', label: 'Approved' }, { value: 'DENIED', label: 'Denied' },
    ] },
  ];
  readonly moreFields: GridFilter[] = [
    { name: 'countyId', label: 'County', allLabel: 'All available counties', options: parseOptions(this.data['counties']) },
    { name: 'replacementDue', label: 'Replacement deadline', allLabel: 'Any deadline', options: [
      { value: '30', label: 'Due in the next 30 days' }, { value: '90', label: 'Due in the next 90 days' }, { value: '-1', label: 'Overdue' },
    ] },
  ];
  private readonly detail = this.data['detailUrl'] ?? '/Permits/Details/';
  private readonly edit = this.data['editUrl'] ?? '';

  readonly columns: Column<BondRow>[] = [
    { key: 'bond', label: 'Bond number', sortKey: 'bondNumber', value: r => r.bondNumber, mono: true, rowHeader: true,
      link: r => (this.edit ? this.edit + r.bondId : null) },
    { key: 'permit', label: 'Permit', sortKey: 'permitNumber', value: r => `${r.permitNumber ?? 'Pending'} - ${r.commonName}`,
      link: r => this.detail + r.permitId + '?tab=bonds' },
    { key: 'status', label: 'Status', sortKey: 'status', value: r => r.bondStatusCode.toLowerCase(), statusCode: r => r.bondStatusCode.toLowerCase() },
    { key: 'decision', label: 'Decision', value: r => r.decisionCode.toLowerCase() },
    { key: 'county', label: 'County', value: r => r.countyName },
    { key: 'issuer', label: 'Issuing institution', sortKey: 'issuedBy', value: r => r.issuedBy },
    { key: 'amount', label: 'Coverage', sortKey: 'bondAmount', value: r => money(r.bondAmount), numeric: true },
    { key: 'type', label: 'Type', value: r => BOND_TYPES[r.bondTypeCode] ?? r.bondTypeCode },
    { key: 'action', label: 'Action', value: r => r.actionTypeCode.toLowerCase() },
    { key: 'issued', label: 'Issued', sortKey: 'issueDate', value: r => usDate(r.issueDate) },
    { key: 'due', label: 'Replacement due', value: r => usDate(r.replacementDueDate) },
  ];

  ngOnInit(): void { this.store.start([...this.fields, ...this.moreFields], 'bond-'); }
}

// ------------------------------------------------------------------------------------------------------------------
// Audit log
// ------------------------------------------------------------------------------------------------------------------
@Component({
  selector: 'smog-activity-grid',
  changeDetection: ChangeDetectionStrategy.OnPush,
  imports: [DataGrid, GridFilters],
  template: `
    <smog-grid-filters prefix="audit" label="Find audit events" [fields]="fields" [moreFields]="moreFields"
                       [values]="store.filters()" (changed)="store.setFilters($event)" />
    @if (store.error(); as err) { <div class="usa-alert usa-alert--error usa-alert--slim" role="alert"><div class="usa-alert__body"><p class="usa-alert__text">{{ err }}</p></div></div> }
    <smog-data-grid caption="User activity, newest first" [columns]="columns" [rows]="store.rows()" [total]="store.total()" [page]="store.page()"
                    [pageSize]="store.pageSize" [loading]="store.loading()" (pageChange)="store.setPage($event)" />
  `,
})
export class ActivityGrid implements OnInit {
  private readonly data = (inject(ElementRef).nativeElement as HTMLElement).dataset;
  readonly store = new GridStore<ActivityRow>(this.data['api'] ?? '/api/activity', 50);
  private readonly eventTypes = [
    'LOGIN_PASSWORD_OK', 'LOGIN_PASSWORD_FAILED', 'LOGIN_LOCKED_OUT', 'OTP_SENT', 'OTP_VERIFIED', 'OTP_FAILED', 'LOGOUT',
    'SESSION_WARNING', 'SESSION_EXTENDED', 'SESSION_ENDED', 'PAGE_VIEW', 'API_REQUEST', 'SEARCH', 'CREATE', 'UPDATE',
    'STATUS_CHANGE', 'PII_REVEAL', 'ACCESS_DENIED',
    'RATE_LIMITED', 'USER_ADMIN', 'ROLE_ADMIN', 'DELETE', 'PASSWORD_CHANGE', 'PASSWORD_RESET_REQUESTED', 'PASSWORD_RESET_CODE_SENT',
    'PASSWORD_RESET', 'SERVICE_JOB', 'AUDIT_WRITER_STARTED', 'AUDIT_WRITER_STOPPED', 'AUDIT_HEARTBEAT',
    'AUDIT_GAP', 'REQUEST',
  ];

  readonly fields: GridFilter[] = [
    { name: 'user', label: 'User name', type: 'search', hint: 'Exact name from the User column', maxLength: 100 },
    { name: 'eventType', label: 'Event type', allLabel: 'All events', options: this.eventTypes.sort()
      .map(value => ({ value, label: value.replaceAll('_', ' ').toLowerCase().replace(/^./, c => c.toUpperCase()) })) },
    { name: 'outcome', label: 'Outcome', allLabel: 'All outcomes', options: [
      { value: 'SUCCESS', label: 'Success' }, { value: 'FAILURE', label: 'Failure' }, { value: 'DENIED', label: 'Denied' },
    ] },
    { name: 'fromDate', label: 'From (Eastern)', type: 'date' },
    { name: 'throughDate', label: 'Through (Eastern)', type: 'date' },
  ];
  readonly moreFields: GridFilter[] = [
    { name: 'ip', label: 'Client IP address', maxLength: 45 },
    { name: 'proxyIp', label: 'Proxy IP address', maxLength: 45 },
    { name: 'reference', label: 'Reference', hint: 'Reference from an error message', maxLength: 64 },
    { name: 'actorType', label: 'Actor type', allLabel: 'All actors', options: [
      { value: 'USER', label: 'Signed-in user' }, { value: 'ANONYMOUS', label: 'Anonymous' }, { value: 'SERVICE', label: 'Service' },
    ] },
    { name: 'disclosure', label: 'SSN shown', allLabel: 'All events', options: [
      { value: 'FULL', label: 'Full SSN' }, { value: 'MASKED', label: 'Masked SSN' }, { value: 'NONE', label: 'No SSN' },
    ] },
  ];

  readonly columns: Column<ActivityRow>[] = [
    { key: 'when', label: 'When (Eastern)', value: r => easternTime(r.occurredUtc), rowHeader: true },
    { key: 'user', label: 'User', value: r => r.userName },
    { key: 'event', label: 'Event', value: r => r.eventType, mono: true },
    { key: 'outcome', label: 'Outcome', value: r => r.outcome,
      statusCode: r => (r.outcome === 'SUCCESS' ? 'iss' : r.outcome === 'DENIED' ? 'error' : 'warn') },
    { key: 'reason', label: 'Reason', value: r => r.reasonCode, mono: true },
    { key: 'record', label: 'Record', value: r => (r.entityType ? `${r.entityType} ${r.entityKey ?? ''}`.trim() : null) },
    { key: 'ssn', label: 'SSN shown', value: r => r.disclosure },
    { key: 'rows', label: 'Rows', value: r => (r.resultCount === null ? null : String(r.resultCount)) },
    { key: 'details', label: 'Details', value: r => r.details },
    { key: 'request', label: 'Request', value: r => (r.requestPath ? `${r.httpMethod} ${r.requestPath} → ${r.statusCode}` : null), mono: true },
    { key: 'ip', label: 'Client IP address', value: r => r.ipAddress, mono: true },
    { key: 'proxyIp', label: 'Proxy IP address', value: r => r.proxyIpAddress, mono: true },
    { key: 'session', label: 'Session', value: r => r.sessionId?.substring(0, 8) ?? null, mono: true },
    { key: 'reference', label: 'Reference', value: r => r.correlationId, mono: true },
  ];

  ngOnInit(): void { this.store.start([...this.fields, ...this.moreFields]); }
}

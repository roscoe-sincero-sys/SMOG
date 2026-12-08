import { HttpClient, HttpErrorResponse, HttpParams } from '@angular/common/http';
import { inject, signal } from '@angular/core';
import { PagedResult } from './data-grid';

/**
 * State and loading for one server-paged grid. Applied filters are kept in the page URL so they survive a return
 * from a record. Paging and sorting re-query the endpoint, and superseded responses are discarded.
 */
export class GridStore<T> {
  private readonly http = inject(HttpClient);
  private requestId = 0;
  private filterKeys: string[] = [];
  private queryPrefix = '';

  readonly rows = signal<T[]>([]);
  readonly total = signal(0);
  readonly page = signal(1);
  readonly sortBy = signal<string | null>(null);
  readonly sortDesc = signal(false);
  readonly loading = signal(false);
  readonly error = signal<string | null>(null);
  readonly filters = signal<Record<string, string>>({});

  constructor(private readonly url: string, readonly pageSize = 25, defaultSort: string | null = null, defaultDesc = false) {
    this.sortBy.set(defaultSort);
    this.sortDesc.set(defaultDesc);
  }

  start(fields: { name: string }[], queryPrefix = ''): void {
    this.filterKeys = fields.map(field => field.name);
    this.queryPrefix = queryPrefix;
    const query = new URLSearchParams(location.search);
    this.filters.set(Object.fromEntries(this.filterKeys.map(key => [key, query.get(queryPrefix + key) ?? ''])));
    this.load();
  }

  setFilters(filters: Record<string, string>): void {
    this.filters.set(filters);
    this.page.set(1);
    const pageUrl = new URL(location.href);
    for (const key of this.filterKeys) {
      const queryKey = this.queryPrefix + key;
      if (filters[key]) pageUrl.searchParams.set(queryKey, filters[key]);
      else pageUrl.searchParams.delete(queryKey);
    }
    history.replaceState(history.state, '', pageUrl);
    this.load();
  }

  setSort(sortBy: string, desc: boolean): void {
    this.sortBy.set(sortBy);
    this.sortDesc.set(desc);
    this.page.set(1);
    this.load();
  }

  setPage(page: number): void {
    this.page.set(page);
    this.load();
  }

  load(): void {
    const id = ++this.requestId;
    let params = new HttpParams().set('page', this.page()).set('pageSize', this.pageSize);
    if (this.sortBy()) params = params.set('sort', this.sortBy()!).set('desc', this.sortDesc());
    for (const [k, v] of Object.entries(this.filters())) if (v) params = params.set(k, v);

    this.loading.set(true);
    this.error.set(null);
    this.http.get<PagedResult<T>>(this.url, { params }).subscribe({
      next: r => {
        if (id !== this.requestId) return;
        this.rows.set(r.items);
        this.total.set(r.totalCount);
        this.loading.set(false);
      },
      error: (e: HttpErrorResponse) => {
        if (id !== this.requestId) return;
        this.loading.set(false);
        this.rows.set([]);
        this.total.set(0);
        if (e.status === 401) { window.location.href = '/Account/Login?returnUrl=' + encodeURIComponent(location.pathname + location.search); return; }
        this.error.set(e.status === 403 ? 'You do not have permission to view this list.' : 'The list could not be loaded. Try again.');
      },
    });
  }
}

/** Reads the host element's data-* attributes (set by the Razor page). */
export function hostData(el: HTMLElement): DOMStringMap { return el.dataset; }

export interface Option { value: string; label: string; }

export function parseOptions(json: string | undefined): Option[] {
  try { return json ? (JSON.parse(json) as Option[]) : []; } catch { return []; }
}

const usd = new Intl.NumberFormat('en-US', { style: 'currency', currency: 'USD' });
export const money = (v: number | null | undefined) => (v === null || v === undefined ? null : usd.format(v));

/** Formats an ISO date (yyyy-mm-dd...) as mm/dd/yyyy without time-zone shifting. */
export function usDate(v: string | null | undefined): string | null {
  if (!v) return null;
  const [y, m, d] = v.substring(0, 10).split('-');
  return `${m}/${d}/${y}`;
}

const eastern = new Intl.DateTimeFormat('en-US', {
  timeZone: 'America/New_York', year: 'numeric', month: '2-digit', day: '2-digit', hour: 'numeric', minute: '2-digit', second: '2-digit',
});
/** Formats a UTC timestamp from the server in Maryland local time. */
export function easternTime(v: string | null | undefined): string | null {
  if (!v) return null;
  const iso = /[zZ]|[+-]\d\d:\d\d$/.test(v) ? v : v + 'Z';
  return eastern.format(new Date(iso));
}

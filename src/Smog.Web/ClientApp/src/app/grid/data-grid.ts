import { NgTemplateOutlet } from '@angular/common';
import { ChangeDetectionStrategy, Component, computed, input, output } from '@angular/core';

/** One column of a {@link DataGrid}. */
export interface Column<T> {
  key: string;
  label: string;
  /** Sort key sent to the server; omit for an unsortable column. */
  sortKey?: string;
  value: (row: T) => string | number | null | undefined;
  /** Makes the cell a link to this URL. */
  link?: (row: T) => string | null;
  numeric?: boolean;
  mono?: boolean;
  /** Renders the cell as a status tag; the value is the label, statusCode() the CSS modifier. */
  statusCode?: (row: T) => string;
  /** The cell that names the row: rendered as <th scope="row">. */
  rowHeader?: boolean;
}

export interface PagedResult<T> {
  items: T[];
  totalCount: number;
  pageNumber: number;
  pageSize: number;
}

/**
 * Accessible, server-paged data table styled with USWDS.
 * - <caption> names the table; sortable headers are buttons with aria-sort on the <th>.
 * - A polite live region announces the result count and the current sort after every load.
 * - Pagination is a <nav> landmark with aria-current on the current page.
 */
@Component({
  selector: 'smog-data-grid',
  changeDetection: ChangeDetectionStrategy.OnPush,
  template: `
    <p class="usa-sr-only" role="status" aria-live="polite">{{ statusText() }}</p>
    <div class="usa-table-container--scrollable smog-ng-grid" role="region" tabindex="0" [attr.aria-busy]="loading()" [attr.aria-label]="caption() + ' (scrollable)'">
      <table class="usa-table usa-table--borderless usa-table--striped smog-table">
        <caption>{{ caption() }} <span class="smog-ng-grid__count">{{ rangeText() }}</span></caption>
        <thead>
          <tr>
            @for (col of columns(); track col.key) {
              <th scope="col" [class.text-right]="col.numeric" [attr.aria-sort]="ariaSort(col)">
                @if (col.sortKey) {
                  <button type="button" class="usa-button usa-button--unstyled smog-ng-sort" (click)="toggleSort(col)">
                    {{ col.label }}
                    <span aria-hidden="true" class="smog-ng-sort__icon">{{ sortIcon(col) }}</span>
                  </button>
                } @else {
                  {{ col.label }}
                }
              </th>
            }
          </tr>
        </thead>
        <tbody>
          @if (!loading() && rows().length === 0) {
            <tr><td [attr.colspan]="columns().length">{{ emptyText() }}</td></tr>
          }
          @for (row of rows(); track $index) {
            <tr>
              @for (col of columns(); track col.key) {
                @if (col.rowHeader) {
                  <th scope="row" [class.text-right]="col.numeric" [class.smog-mono]="col.mono">
                    <ng-container *ngTemplateOutlet="cell; context: { $implicit: row, col: col }" />
                  </th>
                } @else {
                  <td [class.text-right]="col.numeric" [class.smog-mono]="col.mono">
                    <ng-container *ngTemplateOutlet="cell; context: { $implicit: row, col: col }" />
                  </td>
                }
              }
            </tr>
          }
        </tbody>
      </table>
    </div>

    <ng-template #cell let-row let-col="col">
      @let text = display(col, row);
      @if (col.link && col.link(row); as href) {
        <a [href]="href">{{ text }}</a>
      } @else if (col.statusCode) {
        <span [class]="'usa-tag smog-status smog-status--' + col.statusCode(row)">{{ text }}</span>
      } @else {
        {{ text }}
      }
    </ng-template>

    @if (pageCount() > 1) {
      <nav aria-label="Pagination" class="usa-pagination">
        <ul class="usa-pagination__list">
          @if (page() > 1) {
            <li class="usa-pagination__item usa-pagination__arrow">
              <button type="button" class="usa-pagination__link usa-pagination__previous-page usa-button usa-button--unstyled" (click)="pageChange.emit(page() - 1)">
                <span class="usa-pagination__link-text">Previous</span><span class="usa-sr-only"> page</span>
              </button>
            </li>
          }
          @for (p of pageWindow(); track $index) {
            @if (p === 0) {
              <li class="usa-pagination__item usa-pagination__overflow" aria-label="ellipsis indicating non-visible pages"><span>…</span></li>
            } @else {
              <li class="usa-pagination__item usa-pagination__page-no">
                <button type="button" class="usa-pagination__button" [class.usa-current]="p === page()"
                        [attr.aria-current]="p === page() ? 'page' : null" [attr.aria-label]="'Page ' + p" (click)="pageChange.emit(p)">{{ p }}</button>
              </li>
            }
          }
          @if (page() < pageCount()) {
            <li class="usa-pagination__item usa-pagination__arrow">
              <button type="button" class="usa-pagination__link usa-pagination__next-page usa-button usa-button--unstyled" (click)="pageChange.emit(page() + 1)">
                <span class="usa-pagination__link-text">Next</span><span class="usa-sr-only"> page</span>
              </button>
            </li>
          }
        </ul>
      </nav>
    }
  `,
  imports: [NgTemplateOutlet],
})
export class DataGrid<T> {
  readonly caption = input.required<string>();
  readonly columns = input.required<Column<T>[]>();
  readonly rows = input<T[]>([]);
  readonly total = input(0);
  readonly page = input(1);
  readonly pageSize = input(25);
  readonly sortBy = input<string | null>(null);
  readonly sortDesc = input(false);
  readonly loading = input(false);
  readonly emptyText = input('No matching records.');

  readonly sortChange = output<{ sortBy: string; desc: boolean }>();
  readonly pageChange = output<number>();

  readonly pageCount = computed(() => Math.max(1, Math.ceil(this.total() / this.pageSize())));

  readonly rangeText = computed(() => {
    if (this.total() === 0) return '(no results)';
    const first = (this.page() - 1) * this.pageSize() + 1;
    const last = Math.min(this.total(), this.page() * this.pageSize());
    return `(showing ${first}–${last} of ${this.total()})`;
  });

  readonly statusText = computed(() => {
    if (this.loading()) return 'Loading…';
    const sortCol = this.columns().find(c => c.sortKey === this.sortBy());
    const sort = sortCol ? ` Sorted by ${sortCol.label}, ${this.sortDesc() ? 'descending' : 'ascending'}.` : '';
    return `${this.caption()}: ${this.total()} result${this.total() === 1 ? '' : 's'}, page ${this.page()} of ${this.pageCount()}.${sort}`;
  });

  /** Page numbers to show, with 0 marking an ellipsis: 1 … 4 5 [6] 7 8 … 20 */
  readonly pageWindow = computed(() => {
    const n = this.pageCount(), p = this.page();
    if (n <= 7) return Array.from({ length: n }, (_, i) => i + 1);
    const pages = new Set([1, n, p - 1, p, p + 1].filter(x => x >= 1 && x <= n));
    const sorted = [...pages].sort((a, b) => a - b);
    const out: number[] = [];
    sorted.forEach((x, i) => { if (i > 0 && x - sorted[i - 1] > 1) out.push(0); out.push(x); });
    return out;
  });

  ariaSort(col: Column<T>): string | null {
    if (!col.sortKey) return null;
    if (col.sortKey !== this.sortBy()) return 'none';
    return this.sortDesc() ? 'descending' : 'ascending';
  }

  sortIcon(col: Column<T>): string {
    if (col.sortKey !== this.sortBy()) return '↕';
    return this.sortDesc() ? '▼' : '▲';
  }

  toggleSort(col: Column<T>): void {
    if (!col.sortKey) return;
    const desc = col.sortKey === this.sortBy() ? !this.sortDesc() : false;
    this.sortChange.emit({ sortBy: col.sortKey, desc });
  }

  display(col: Column<T>, row: T): string {
    const v = col.value(row);
    return v === null || v === undefined || v === '' ? '—' : String(v);
  }
}


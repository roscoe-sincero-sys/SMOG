import { NgTemplateOutlet } from '@angular/common';
import { ChangeDetectionStrategy, Component, computed, input, output } from '@angular/core';
import { Option } from './grid-store';

export interface GridFilter {
  name: string;
  label: string;
  type?: 'search' | 'text' | 'date';
  options?: Option[];
  allLabel?: string;
  hint?: string;
  maxLength?: number;
}

@Component({
  selector: 'smog-grid-filters',
  changeDetection: ChangeDetectionStrategy.OnPush,
  imports: [NgTemplateOutlet],
  template: `
    <form #form class="smog-filters smog-filters--list" role="search" [attr.aria-label]="label()" (submit)="apply($event, form)">
      <div class="smog-filter-fields">
        @for (field of fields(); track field.name) {
          <ng-container *ngTemplateOutlet="control; context: { $implicit: field }" />
        }
      </div>
      @if (moreFields().length > 0) {
        <details class="smog-filter-more" [open]="moreInUse()">
          <summary>More filters</summary>
          <div class="smog-filter-fields">
            @for (field of moreFields(); track field.name) {
              <ng-container *ngTemplateOutlet="control; context: { $implicit: field }" />
            }
          </div>
        </details>
      }
      <div class="smog-filter-actions">
        <button class="usa-button smog-button--primary" type="submit">Apply filters</button>
        <button class="usa-button usa-button--outline" type="button" (click)="form.reset(); changed.emit({})">Clear filters</button>
      </div>
    </form>

    <ng-template #control let-field>
      @let id = prefix() + '-' + field.name;
      @let value = values()[field.name] || '';
      <div class="usa-form-group">
        <label class="usa-label" [for]="id">{{ field.label }}</label>
        @if (field.options) {
          <select class="usa-select" [id]="id" [name]="field.name" [attr.aria-describedby]="field.hint ? id + '-hint' : null">
            <option value="" [selected]="!value">{{ field.allLabel }}</option>
            @for (option of field.options; track option.value) {
              <option [value]="option.value" [selected]="option.value === value">{{ option.label }}</option>
            }
          </select>
        } @else {
          <input class="usa-input" [id]="id" [name]="field.name" [type]="field.type || 'text'" [value]="value"
                 [attr.maxlength]="field.maxLength ?? null" [attr.aria-describedby]="field.hint ? id + '-hint' : null" />
        }
        @if (field.hint) { <span class="usa-hint" [id]="id + '-hint'">{{ field.hint }}</span> }
      </div>
    </ng-template>
  `,
})
export class GridFilters {
  readonly label = input.required<string>();
  readonly prefix = input.required<string>();
  readonly fields = input.required<GridFilter[]>();
  readonly moreFields = input<GridFilter[]>([]);
  readonly values = input.required<Record<string, string>>();
  readonly changed = output<Record<string, string>>();
  readonly moreInUse = computed(() => this.moreFields().some(field => !!this.values()[field.name]));

  apply(event: Event, form: HTMLFormElement): void {
    event.preventDefault();
    const values = new FormData(form);
    const filters = Object.fromEntries([...values].map(([key, value]) => [key, String(value).trim()]));
    this.changed.emit(filters);
  }
}

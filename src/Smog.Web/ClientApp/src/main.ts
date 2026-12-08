import { Type } from '@angular/core';
import { bootstrapApplication } from '@angular/platform-browser';
import { appConfig } from './app/app.config';
import { ActivityGrid, BondGrid, LicenseGrid, PermitGrid } from './app/grids';

// The Angular client provides "islands" inside server-rendered Razor pages: each data-heavy grid is its own small
// application, bootstrapped only when its host element is on the page. Everything else is Razor + htmx.
const islands: [string, Type<unknown>][] = [
  ['smog-permit-grid', PermitGrid],
  ['smog-license-grid', LicenseGrid],
  ['smog-bond-grid', BondGrid],
  ['smog-activity-grid', ActivityGrid],
];

for (const [selector, component] of islands) {
  if (document.querySelector(selector)) {
    bootstrapApplication(component, appConfig).catch(err => console.error(err));
  }
}

// Copies the front-end libraries the Razor pages use from node_modules into ../wwwroot/lib, so the site serves them
// itself (no third-party CDN, which also keeps the Content-Security-Policy to 'self'). Run by `npm run build`.
import { cpSync, mkdirSync, rmSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
const modules = join(here, '..', 'node_modules');
const lib = join(here, '..', '..', 'wwwroot', 'lib');

const copies = [
  ['@uswds/uswds/dist/css/uswds.min.css', 'uswds/css/uswds.min.css'],
  ['@uswds/uswds/dist/js/uswds.min.js', 'uswds/js/uswds.min.js'],
  ['@uswds/uswds/dist/js/uswds-init.min.js', 'uswds/js/uswds-init.min.js'],
  ['@uswds/uswds/dist/img', 'uswds/img'],
  ['@uswds/uswds/dist/fonts', 'uswds/fonts'],
  ['htmx.org/dist/htmx.min.js', 'htmx/htmx.min.js'],
  ['leaflet/dist/leaflet.js', 'leaflet/leaflet.js'],
  ['leaflet/dist/leaflet.css', 'leaflet/leaflet.css'],
  ['leaflet/dist/images', 'leaflet/images'],
];

rmSync(lib, { recursive: true, force: true });
for (const [from, to] of copies) {
  const target = join(lib, to);
  mkdirSync(dirname(target), { recursive: true });
  cpSync(join(modules, from), target, { recursive: true });
}
console.log(`Copied ${copies.length} vendor assets to ${lib}`);

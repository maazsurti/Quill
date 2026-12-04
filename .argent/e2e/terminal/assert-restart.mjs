import { readFileSync } from 'node:fs';
const value = readFileSync('/private/tmp/quill-e2e-fixtures/terminal/markers/restart.txt', 'utf8').trim();
if (value !== '/private/tmp/quill-e2e-fixtures/terminal/repo restarted-ok') throw new Error('restarted shell mismatch: ' + value);
console.log('PASS restart ' + value);

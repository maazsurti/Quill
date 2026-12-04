import { readFileSync } from 'node:fs';
const value = readFileSync('/private/tmp/quill-e2e-fixtures/terminal/markers/pwd.txt', 'utf8').trim();
if (value !== '/private/tmp/quill-e2e-fixtures/terminal/repo') throw new Error('unexpected terminal working directory: ' + value);
console.log('PASS pwd ' + value);

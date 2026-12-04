import { readFileSync } from 'node:fs';
const value = readFileSync('/private/tmp/quill-e2e-fixtures/terminal/markers/resize.txt', 'utf8').trim();
if (value !== '/private/tmp/quill-e2e-fixtures/terminal/repo resize-ok') throw new Error('resized pane shell mismatch: ' + value);
console.log('PASS resize ' + value);

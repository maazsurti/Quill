import { readFileSync } from 'node:fs';
const lines = readFileSync('/private/tmp/quill-e2e-fixtures/terminal/markers/long.txt', 'utf8').trim().split('\n');
if (lines.length < 1000 || lines[0] !== 'line-1' || lines.at(-1) !== 'line-1200') throw new Error('long output mismatch: ' + lines.length);
console.log('PASS long ' + lines.length);

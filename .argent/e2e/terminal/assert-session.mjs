import { readFileSync } from 'node:fs';
const before = readFileSync('/private/tmp/quill-e2e-fixtures/terminal/markers/session-before.txt', 'utf8').trim();
const after = readFileSync('/private/tmp/quill-e2e-fixtures/terminal/markers/session-after.txt', 'utf8').trim();
if (before !== '/private/tmp/quill-e2e-fixtures/terminal/repo session-1') throw new Error('session before mismatch: ' + before);
if (after !== '/private/tmp/quill-e2e-fixtures/terminal/repo session-2') throw new Error('session after mismatch: ' + after);
console.log('PASS session ' + before + ' | ' + after);

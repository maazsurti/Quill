import { readFileSync } from 'node:fs';
const value = readFileSync('/private/tmp/quill-e2e-fixtures/terminal/markers/unicode.txt', 'utf8').trim();
if (value !== '/private/tmp/quill-e2e-fixtures/terminal/unicode ünicode 空格') throw new Error('unexpected unicode working directory: ' + value);
console.log('PASS unicode ' + value);

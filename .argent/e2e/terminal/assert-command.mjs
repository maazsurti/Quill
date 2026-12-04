import { readFileSync } from 'node:fs';
const value = readFileSync('/private/tmp/quill-e2e-fixtures/terminal/markers/command.txt', 'utf8').trim();
if (!/^terminal-command-ok\|\/bin\/zsh\|[0-9a-zA-Z]*l[0-9a-zA-Z]*\|xterm-256color$/.test(value)) throw new Error('command output mismatch: ' + value);
console.log('PASS command ' + value);

import { spawnSync } from 'node:child_process';
import { mkdtempSync, readFileSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

const fixture = '/private/tmp/quill-e2e-fixtures/editor-hover/target/Sources/main.swift';

const source = String.raw`
import Foundation

let name = Notification.Name("Quill.e2e.hover")
let offset = Int(CommandLine.arguments[1] ?? "0") ?? 0
let action = CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : ""
DistributedNotificationCenter.default().postNotificationName(
    name,
    object: nil,
    userInfo: ["offset": offset, "key": action],
    deliverImmediately: true
)
`;

const directory = mkdtempSync(join(tmpdir(), 'quill-hover-post-'));
const path = join(directory, 'post.swift');
writeFileSync(path, source);

export function offsetOf(needle) {
    const text = readFileSync(fixture, 'utf8');
    const index = text.indexOf(needle);
    if (index < 0) {
        throw new Error('missing fixture text: ' + needle);
    }
    return index;
}

export function whitespaceOffset() {
    const text = readFileSync(fixture, 'utf8');
    const index = text.indexOf('\n \n');
    if (index < 0) {
        throw new Error('missing whitespace line');
    }
    return index + 1;
}

export async function hover(offset, holdMs = 0, action = '') {
    const result = spawnSync('swift', [path, String(offset), action], { encoding: 'utf8', timeout: 60000 });
    process.stdout.write(result.stdout ?? '');
    process.stderr.write(result.stderr ?? '');
    if (result.status !== 0) {
        throw new Error('hover post failed: ' + (result.stdout ?? '') + (result.stderr ?? ''));
    }
    if (holdMs > 0) {
        await new Promise((resolve) => setTimeout(resolve, holdMs));
    }
}

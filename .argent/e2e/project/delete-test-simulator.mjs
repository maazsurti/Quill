import { execFileSync } from 'node:child_process';

const listed = execFileSync('xcrun', ['simctl', 'list', 'devices', '-j'], { encoding: 'utf8' });
const payload = JSON.parse(listed);
for (const devices of Object.values(payload.devices)) {
  for (const device of devices) {
    if (device.name === 'Quill Test E2E') {
      execFileSync('xcrun', ['simctl', 'delete', device.udid], { stdio: 'ignore' });
    }
  }
}
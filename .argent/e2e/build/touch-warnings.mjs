import { writeFileSync } from 'node:fs';

writeFileSync('/private/tmp/quill-e2e-fixtures/build/BuildWarnings/Sources/main.swift', "import Foundation\n\nfunc warn() {\n    let unused: Int = 42\n}\n\nwarn()\n");

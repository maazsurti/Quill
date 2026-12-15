import { writeFileSync } from 'node:fs';

writeFileSync('/private/tmp/quill-e2e-fixtures/finalverify/FinalWarnings/Sources/main.swift', "import Foundation\n\nfunc warn() {\n    let unusedFinal: Int = 42\n}\n\nwarn()\nprint(\"FinalWarnings ok\")\n");

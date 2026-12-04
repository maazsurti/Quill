import { writeFileSync } from 'node:fs';

writeFileSync('/private/tmp/quill-e2e-fixtures/build/BuildFixable/Sources/main.swift', "import Foundation\n\nlet answer: Int = 42\n\nprint(answer)\n");

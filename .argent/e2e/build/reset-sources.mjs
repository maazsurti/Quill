import { writeFileSync } from 'node:fs';

writeFileSync('/private/tmp/quill-e2e-fixtures/build/BuildFixable/Sources/main.swift', "import Foundation\n\nlet answer: Int = \"not an integer\"\n\nprint(answer)\n");

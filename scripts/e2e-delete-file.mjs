import { writeFileSync, renameSync } from 'node:fs'

const path = '/private/tmp/quill-e2e-fixtures/deleted/Gone.swift'
writeFileSync(path, 'let gone = 1\n')
renameSync(path, path + '.removed')

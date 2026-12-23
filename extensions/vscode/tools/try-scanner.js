// Runs a real gitstrip-scan through the extension's scanner module and prints what the extension
// would do. Usage: node tools/try-scanner.js <folder> [path/to/gitstrip-scan]
'use strict';
const path = require('node:path');
const { findScanner, runScanner } = require('../out/scanner');
const { decide, fingerprint, isUrgent, resolveFindingFile } = require('../out/model');

async function main() {
    const folder = path.resolve(process.argv[2] ?? '.');
    const scanner = process.argv[3] ?? findScanner('', process.env.PATH, [folder]);
    if (!scanner) {
        throw new Error('gitstrip-scan not found');
    }
    console.log(`scanner: ${scanner}\nfolder:  ${folder}`);
    const result = await runScanner(scanner, folder, 120000).promise;
    console.log(`gitstrip-scan ${result.toolVersion}, ${result.scannedFiles} files, decision: ${decide(result.findings)}`);
    console.log(`fingerprint: ${fingerprint(result.findings)}`);
    for (const f of result.findings) {
        const file = resolveFindingFile(folder, f);
        console.log(`  ${isUrgent(f) ? 'URGENT' : '      '} ${f.risk.padEnd(8)} ${f.rule.padEnd(24)} ${f.path}${f.container ? ` (in ${f.container})` : ''}${file ? `  -> problem on ${path.relative(folder, file)}` : ''}`);
    }
}
main().catch((e) => {
    console.error(e.message);
    process.exit(2);
});

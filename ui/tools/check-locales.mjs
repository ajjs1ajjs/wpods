import { readdir, readFile } from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const dir = fileURLToPath(new URL('../../src/WPods/locales/', import.meta.url));
const files = (await readdir(dir)).filter((name) => name.endsWith('.json'));
const readLabels = async (name) => JSON.parse(await readFile(path.join(dir, name), 'utf8')).labels;
const reference = await readLabels('en-US.json');
const placeholders = (text) => [...text.matchAll(/\{\w+\}/gu)].map((match) => match[0]).sort().join(',');
let failures = 0;
for (const file of files) {
  const labels = await readLabels(file);
  for (const key of new Set([...Object.keys(reference), ...Object.keys(labels)])) {
    if (typeof reference[key] !== 'string' || typeof labels[key] !== 'string' ||
        !labels[key].trim() || placeholders(reference[key]) !== placeholders(labels[key])) {
      console.error(`${file}: invalid or missing label ${key}`);
      failures++;
    }
  }
}
if (failures) process.exit(1);
console.log(`Checked ${files.length} locales and ${Object.keys(reference).length} labels.`);

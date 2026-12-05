#!/usr/bin/env node
// SPDX-License-Identifier: AGPL-3.0-or-later
// Copy MuscleMap geometry exactly; retain the MIT notice in native/NOTICE.md.
// Run with --check to verify the bundled resource without writing any files.
import fs from 'node:fs';
import path from 'node:path';
import { createHash } from 'node:crypto';
import { fileURLToPath } from 'node:url';

const nativeRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const sourcePath = path.resolve(nativeRoot, '../frontend/src/lib/body-paths.js');
const resourcePath = path.join(nativeRoot, 'iOS/Resources/BodyMapGeometry.json');

function orderedKeys(actual, expected, location) {
  if (!actual || typeof actual !== 'object' || Array.isArray(actual) ||
      JSON.stringify(Object.keys(actual)) !== JSON.stringify(Object.keys(expected))) {
    throw new Error(`Geometry keys or order differ at ${location}`);
  }
}

function compare(actual, expected) {
  orderedKeys(actual, expected, 'root');
  for (const body of Object.keys(expected)) {
    orderedKeys(actual[body], expected[body], body);
    for (const side of Object.keys(expected[body])) {
      const location = `${body}.${side}`;
      const source = expected[body][side];
      const bundled = actual[body][side];
      orderedKeys(bundled, source, location);
      if (bundled.vb !== source.vb) throw new Error(`ViewBox differs at ${location}`);
      orderedKeys(bundled.p, source.p, `${location}.parts`);
      for (const part of Object.keys(source.p)) {
        const paths = bundled.p[part];
        if (!Array.isArray(paths) || paths.length !== source.p[part].length) {
          throw new Error(`Path count differs at ${location}.${part}`);
        }
        for (let index = 0; index < paths.length; index++) {
          if (paths[index] !== source.p[part][index]) {
            throw new Error(`Path data or order differs at ${location}.${part}[${index}]`);
          }
        }
      }
    }
  }
}

try {
  const args = process.argv.slice(2);
  if (args.length > 1 || args.some(arg => arg !== '--check')) {
    throw new Error('Usage: node native/scripts/sync-body-geometry.mjs [--check]');
  }
  const check = args.includes('--check');
  const bytes = fs.readFileSync(sourcePath);
  const text = bytes.toString('utf8');
  const declaration = /^export default\s+/m.exec(text);
  if (!declaration) throw new Error('Body geometry JSON export was not found');
  // Parse JSON rather than executing the JavaScript module.
  const geometry = JSON.parse(text.slice(declaration.index + declaration[0].length).trim().replace(/;$/, ''));
  if (JSON.stringify(Object.keys(geometry)) !== JSON.stringify(['male', 'female'])) {
    throw new Error('Expected male and female geometry');
  }
  const views = [];
  for (const body of Object.keys(geometry)) {
    if (JSON.stringify(Object.keys(geometry[body])) !== JSON.stringify(['front', 'back'])) {
      throw new Error(`Expected front and back geometry for ${body}`);
    }
    for (const [side, view] of Object.entries(geometry[body])) {
      const box = typeof view.vb === 'string' ? view.vb.trim().split(/\s+/).map(Number) : [];
      if (box.length !== 4 || !box.every(Number.isFinite) || box[2] <= 0 || box[3] <= 0 ||
          !view.p || typeof view.p !== 'object' || Array.isArray(view.p)) {
        throw new Error(`Invalid geometry structure at ${body}.${side}`);
      }
      const paths = Object.values(view.p);
      if (paths.some(values => !Array.isArray(values) || values.some(d => typeof d !== 'string' || !d))) {
        throw new Error(`Invalid path list at ${body}.${side}`);
      }
      views.push({ body, side, viewBox: view.vb, parts: paths.length,
        paths: paths.reduce((count, values) => count + values.length, 0) });
    }
  }
  const totalPaths = views.reduce((count, view) => count + view.paths, 0);
  if (totalPaths !== 333) throw new Error(`Expected 333 original paths, found ${totalPaths}`);
  if (!check) {
    fs.mkdirSync(path.dirname(resourcePath), { recursive: true });
    fs.writeFileSync(resourcePath, JSON.stringify(geometry) + '\n');
  }
  compare(JSON.parse(fs.readFileSync(resourcePath, 'utf8')), geometry);
  console.log(JSON.stringify({ mode: check ? 'check' : 'sync',
    source: 'frontend/src/lib/body-paths.js', resource: 'native/iOS/Resources/BodyMapGeometry.json',
    sourceSHA256: createHash('sha256').update(bytes).digest('hex'), views, totalPaths }));
} catch (error) {
  console.error(`Body geometry: ${error.message}`);
  process.exitCode = 1;
}

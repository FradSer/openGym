#!/usr/bin/env node
// SPDX-License-Identifier: AGPL-3.0-or-later
import fs from 'node:fs';import path from 'node:path';import {fileURLToPath} from 'node:url';
const root=path.resolve(path.dirname(fileURLToPath(import.meta.url)),'..');
const catalog=JSON.parse(fs.readFileSync(path.join(root,'iOS/Resources/Localizable.xcstrings'),'utf8'));
const coverage=JSON.parse(fs.readFileSync(path.join(root,'docs/localization-coverage.json'),'utf8'));
const names=JSON.parse(fs.readFileSync(path.join(root,'iOS/Resources/ExerciseNames.json'),'utf8'));
if(catalog.version!=='1.0'||catalog.sourceLanguage!=='zh-Hans')throw Error('Bad catalog');
if(Object.keys(catalog.strings).length!==coverage.matchedCount)throw Error('Coverage mismatch');
for(const item of coverage.matched){
 const loc=catalog.strings[item.text]?.localizations;
 if(loc?.en?.stringUnit?.value!==item.sourceKey||loc?.['zh-Hans']?.stringUnit?.value!==item.text)throw Error('Bad round-trip');
 for(const entry of Object.values(loc))if(typeof entry.stringUnit?.value!=='string'||entry.stringUnit.state!=='translated')throw Error('Bad translation');
}
for(const [language,count]of Object.entries(coverage.exerciseNameCounts)){
 const pack=names[language];if(!pack||Object.keys(pack).length!==count||Object.values(pack).some(x=>typeof x!=='string'||!x))throw Error('Invalid names');
}
if(Object.values(names['de-CH']).some(x=>x.includes('ß')))throw Error('Swiss derivative mismatch');
console.log(`PASS localization JSON/schema/exact-source round-trip: ${coverage.matchedCount} static keys, ${Object.keys(names).length} exercise-name packs; ${coverage.unmatchedCount} unmatched and ${coverage.ambiguousCount} ambiguous keys remain untranslated.`);

#!/usr/bin/env node
// SPDX-License-Identifier: AGPL-3.0-or-later
// Reuse exact upstream translations only. Never guesses context or translates new text.
import fs from 'node:fs';
import path from 'node:path';
import {pathToFileURL,fileURLToPath} from 'node:url';
const root=path.resolve(path.dirname(fileURLToPath(import.meta.url)),'..');
const upstream=path.resolve(process.argv[2] || path.join(root,'..'));
const src=path.join(upstream,'frontend/src');
const {LANGS,derivePack}=await import(pathToFileURL(path.join(src,'lib/i18n-core.js')));
const packs={en:{}};
for(const file of fs.readdirSync(path.join(src,'locales')).filter(x=>x.endsWith('.js')).sort()){
  packs[file.slice(0,-3)]=(await import(pathToFileURL(path.join(src,'locales',file)))).default;
}
packs['de-CH']=derivePack('de-CH',packs.de);
const swift=fs.readdirSync(path.join(root,'iOS/OpenGymNative')).filter(x=>x.endsWith('.swift')).sort();
const candidates=new Map();
for(const file of swift){
  const text=fs.readFileSync(path.join(root,'iOS/OpenGymNative',file),'utf8');
  // Only standalone single-line Swift literals without interpolation; dynamic keys remain explicit gaps.
  for(const match of text.matchAll(/"((?:[^"\\\n]|\\.)*)"/g)){
    if(!/[\u3400-\u9fff]/.test(match[1]) || match[1].includes('\\(')) continue;
    let key;try{key=JSON.parse('"'+match[1]+'"')}catch{continue}
    const files=candidates.get(key)||new Set();files.add(file);candidates.set(key,files);
  }
}
const reverse=new Map();
for(const [english,chinese] of Object.entries(packs.zh)){
 if(typeof chinese!=='string' || /\{\d+\}/.test(chinese))continue;
 const keys=reverse.get(chinese)||[];keys.push(english);reverse.set(chinese,keys);
}
const appleLanguage=id=>id==='zh'?'zh-Hans':id==='zh-TW'?'zh-Hant':id;
const strings={},matched=[],unmatched=[],ambiguous=[];
for(const [chinese,files] of [...candidates].sort((a,b)=>a[0].localeCompare(b[0],'en'))){
 const originals=reverse.get(chinese);
 if(!originals){unmatched.push({text:chinese,files:[...files]});continue}
 // If identical Chinese corresponds to different English meanings, never choose a random translation.
 if(originals.length!==1){ambiguous.push({text:chinese,sourceKeys:originals,files:[...files]});continue}
 const source=originals[0],localizations={};
 for(const lang of Object.keys(LANGS)){
  const value=lang==='en'?source:packs[lang]?.[source];
  if(typeof value!=='string' || /\{\d+\}/.test(value))continue;
  localizations[appleLanguage(lang)]={stringUnit:{state:'translated',value}};
 }
 strings[chinese]={comment:`Exact upstream UI key: ${source}`,extractionState:'manual',localizations};
 matched.push({text:chinese,sourceKey:source,locales:Object.keys(localizations),files:[...files]});
}
const names={};
for(const file of fs.readdirSync(path.join(src,'exercise-names')).filter(x=>x.endsWith('.js')).sort()){
 const pack=(await import(pathToFileURL(path.join(src,'exercise-names',file)))).default;
 if(!pack || typeof pack!=='object' || Object.values(pack).some(v=>typeof v!=='string'))throw Error('Invalid names pack');
 names[file.slice(0,-3)]=pack;
}
if(names.de)names['de-CH']=derivePack('de-CH',names.de);
const report={sourceCommit:'b6cfe2bbd3f099523ffbf2677438864e9a09a06f',staticChineseCandidates:candidates.size,matchedCount:matched.length,ambiguousCount:ambiguous.length,unmatchedCount:unmatched.length,matched,ambiguous,unmatched,exerciseNameCounts:Object.fromEntries(Object.entries(names).map(([k,v])=>[k,Object.keys(v).length]))};
const out=path.join(root,'iOS/Resources');fs.mkdirSync(out,{recursive:true});
fs.writeFileSync(path.join(out,'Localizable.xcstrings'),JSON.stringify({sourceLanguage:'zh-Hans',strings,version:'1.0'},null,2)+'\n');
fs.writeFileSync(path.join(out,'ExerciseNames.json'),JSON.stringify(names)+'\n');
fs.writeFileSync(path.join(root,'docs/localization-coverage.json'),JSON.stringify(report,null,2)+'\n');
// Verify generated data can be parsed, exact translations and all source keys survive escaping.
const catalog=JSON.parse(fs.readFileSync(path.join(out,'Localizable.xcstrings')));
if(Object.keys(catalog.strings).length!==matched.length)throw Error('Catalog round-trip failed');
for(const {text,sourceKey}of matched){if(catalog.strings[text].localizations.en?.stringUnit.value!==sourceKey)throw Error('Translation mismatch')}
console.log(JSON.stringify({staticChineseCandidates:candidates.size,matched:matched.length,ambiguous:ambiguous.length,unmatched:unmatched.length,exerciseNameCounts:report.exerciseNameCounts}));

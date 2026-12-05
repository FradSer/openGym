#!/usr/bin/env node
// SPDX-License-Identifier: AGPL-3.0-or-later
import fs from 'node:fs';
import path from 'node:path';
import {fileURLToPath} from 'node:url';

const root=path.resolve(path.dirname(fileURLToPath(import.meta.url)),'..');
const isObject=value=>value!==null&&typeof value==='object'&&!Array.isArray(value);
const hasHan=value=>/\p{Script=Han}/u.test(value);
const formatPattern=/%(?:(\d+)\$)?[-+ #0]*(?:\d+)?(?:\.\d+)?(hh|ll|h|l|z|t|j)?([@diuoxXfFeEgGaAcCsSp%])/g;

// Compare argument positions and types, accepting reordered positional translations.
// %% is a literal percent sign, not an argument.
export function placeholderSignature(value){
 let next=1;
 const result=[];
 for(const match of value.matchAll(formatPattern)){
  if(match[3]==='%')continue;
  result.push(`${match[1]?Number(match[1]):next++}:${match[2]||''}${match[3]}`);
 }
 return result.sort().join(',');
}

function requiredKeys(value){
 if(isObject(value)){
  for(const [key,sources]of Object.entries(value)){
   if(!key||!Array.isArray(sources)||!sources.length||sources.some(source=>typeof source!=='string'||!source.trim()))throw Error(`Bad required-key provenance: ${key}`);
  }
  return Object.keys(value);
 }
 if(Array.isArray(value)){
  const keys=value.map(item=>typeof item==='string'?item:item?.key);
  if(keys.some(key=>typeof key!=='string'||!key)||new Set(keys).size!==keys.length)throw Error('Bad required-key inventory');
  return keys;
 }
 throw Error('Missing requiredKeys source inventory; catalogue entries alone do not prove source coverage');
}

export function validateCatalog(catalog,coverage,names,instructions){
 if(!isObject(catalog)||catalog.version!=='1.0'||catalog.sourceLanguage!=='zh-Hans'||!isObject(catalog.strings))throw Error('Bad catalog');
 if(!isObject(coverage))throw Error('Bad localization coverage');
 if(!Array.isArray(coverage.matched)||coverage.matched.length!==coverage.matchedCount)throw Error('Upstream coverage count mismatch');
 const retained=coverage.retainedUpstream||[];
 if(!Array.isArray(retained))throw Error('Bad retained upstream coverage');
 const errors=[];
 const upstreamKeys=new Set();
 const provenance=new Map();
 for(const item of [...coverage.matched,...retained]){
  if(!isObject(item)||typeof item.text!=='string'||!item.text||typeof item.sourceKey!=='string'||!item.sourceKey){errors.push('Bad upstream provenance entry');continue;}
  if(upstreamKeys.has(item.text))errors.push(`Duplicate upstream coverage: ${item.text}`);
  upstreamKeys.add(item.text);provenance.set(item.text,item);
 }
 const overrides=new Map();
 if(coverage.nativeOverrides!==undefined&&!Array.isArray(coverage.nativeOverrides))errors.push('Bad nativeOverrides list');
 for(const item of Array.isArray(coverage.nativeOverrides)?coverage.nativeOverrides:[]){
  if(!isObject(item)||typeof item.text!=='string'||typeof item.sourceKey!=='string'||typeof item.english!=='string'||!item.english.trim()||
   (item.chinese!==undefined&&(typeof item.chinese!=='string'||!item.chinese.trim()))){
   errors.push('Bad native override');continue;
  }
  if(overrides.has(item.text))errors.push(`Duplicate native override: ${item.text}`);
  if(provenance.get(item.text)?.sourceKey!==item.sourceKey)errors.push(`Native override has no matching upstream provenance: ${item.text}`);
  overrides.set(item.text,item);
 }
 let manualCount=0,extractedCount=0;
 for(const [key,entry]of Object.entries(catalog.strings)){
  if(!isObject(entry)){errors.push(`Bad catalog entry: ${key}`);continue;}
  if(!isObject(entry.localizations)){errors.push(`Missing localizations: ${key}`);continue;}
  if(!upstreamKeys.has(key)){
   if(entry.extractionState==='manual')manualCount++;
   else extractedCount++;
  }
  const signature=placeholderSignature(key);
  // A source-language value is still required explicitly. SwiftUI fallback can
  // otherwise expose opaque keys or Chinese literals in the English interface.
  for(const language of ['en','zh-Hans']){
   const unit=entry.localizations[language]?.stringUnit;
   if(!isObject(unit)||typeof unit.value!=='string'||!unit.value.trim()){
    errors.push(`Missing ${language} translation: ${key}`);continue;
   }
   if(unit.state!=='translated')errors.push(`Unfinished ${language} translation (${unit.state}): ${key}`);
   if(placeholderSignature(unit.value)!==signature)errors.push(`Placeholder mismatch ${language}: ${key}`);
   if(language==='en'&&hasHan(unit.value))errors.push(`Chinese text in English translation: ${key}`);
   const semantic=key.replace(formatPattern,'').trim();
   if(/^[a-z][A-Za-z0-9]*(?:\.[A-Za-z0-9_]+)+$/.test(semantic)&&unit.value.includes(semantic))errors.push(`Untranslated semantic key ${language}: ${key}`);
  }
  // Preserve exact upstream provenance. Intentional native English improvements
  // need a separately recorded override, rather than silently changing history.
  const upstream=provenance.get(key);
  if(upstream){
   const expected=overrides.get(key)?.english??upstream.sourceKey;
   if(entry.localizations.en?.stringUnit?.value!==expected)errors.push(`Upstream English changed without matching override: ${key}`);
   const chinese=overrides.get(key)?.chinese??key;
   if(entry.localizations['zh-Hans']?.stringUnit?.value!==chinese)errors.push(`Upstream Chinese changed without matching override: ${key}`);
  }
  // Other installed languages are retained as legacy resources. Their schema
  // and format arguments remain checked, without claiming they are complete.
  for(const [language,localization]of Object.entries(entry.localizations)){
   if(language==='en'||language==='zh-Hans')continue;
   const unit=localization?.stringUnit;
   if(!isObject(unit)||typeof unit.value!=='string'||!unit.value.trim()||!['new','needs_review','translated'].includes(unit.state)){
    errors.push(`Bad retained translation ${language}: ${key}`);continue;
   }
   if(placeholderSignature(unit.value)!==signature)errors.push(`Retained placeholder mismatch ${language}: ${key}`);
  }
 }
 for(const key of upstreamKeys)if(!Object.hasOwn(catalog.strings,key))errors.push(`Upstream key missing from catalog: ${key}`);
 let required=[];
 try{required=requiredKeys(coverage.requiredKeys);}catch(error){errors.push(error.message);}
 for(const key of required)if(!Object.hasOwn(catalog.strings,key))errors.push(`Source key missing from catalog: ${key}`);
 if(!required.length)errors.push('Required-key source inventory is empty');
 if(!isObject(names)||!isObject(coverage.exerciseNameCounts))errors.push('Bad exercise-name inventory');
 for(const [language,count]of Object.entries(coverage.exerciseNameCounts||{})){
  const pack=names?.[language];
  if(!Number.isSafeInteger(count)||count<0||!isObject(pack)||Object.keys(pack).length!==count||Object.values(pack).some(value=>typeof value!=='string'||!value.trim()))errors.push(`Invalid exercise names: ${language}`);
 }
 if(!isObject(names?.zh)||!Object.keys(names.zh).length)errors.push('Missing Chinese exercise names');
 if(isObject(names?.['de-CH'])&&Object.values(names['de-CH']).some(value=>typeof value==='string'&&value.includes('ß')))errors.push('Swiss derivative mismatch');
 let instructionExerciseCount=0,instructionStepCount=0;
 if(instructions!==undefined){
  if(!isObject(instructions)||Object.keys(instructions).length!==1||!isObject(instructions.zh))errors.push('Bad exercise instruction schema; expected {zh:{id:[steps]}}');
  else for(const [id,steps]of Object.entries(instructions.zh)){
   instructionExerciseCount++;
   if(!Object.hasOwn(names?.zh||{},id))errors.push(`Instruction exercise ID missing from Chinese names: ${id}`);
   if(!Array.isArray(steps)||!steps.length||steps.some(step=>typeof step!=='string'||!step.trim()||!hasHan(step)))errors.push(`Invalid or non-Chinese exercise instructions: ${id}`);
   else instructionStepCount+=steps.length;
  }
  if(!instructionExerciseCount)errors.push('Exercise instructions are empty');
 }
 if(errors.length)throw Error(`Localization validation failed (${errors.length} issues):\n${errors.slice(0,20).join('\n')}${errors.length>20?'\n… remaining issues omitted':''}`);
 return {matchedCount:coverage.matchedCount,retainedUpstreamCount:retained.length,manualCount,extractedCount,
  catalogKeyCount:Object.keys(catalog.strings).length,requiredKeyCount:required.length,nativeOverrideCount:overrides.size,
  instructionExerciseCount,instructionStepCount};
}

if(process.argv[1]&&path.resolve(process.argv[1])===fileURLToPath(import.meta.url)){
 const catalog=JSON.parse(fs.readFileSync(path.join(root,'iOS/Resources/Localizable.xcstrings'),'utf8'));
 const coverage=JSON.parse(fs.readFileSync(path.join(root,'docs/localization-coverage.json'),'utf8'));
 const names=JSON.parse(fs.readFileSync(path.join(root,'iOS/Resources/ExerciseNames.json'),'utf8'));
 const instructionPath=path.join(root,'iOS/Resources/ExerciseInstructions.json');
 const instructions=fs.existsSync(instructionPath)?JSON.parse(fs.readFileSync(instructionPath,'utf8')):undefined;
 const counts=validateCatalog(catalog,coverage,names,instructions);
 console.log(`PASS complete English/Simplified Chinese localization: ${counts.catalogKeyCount} catalog keys; ${counts.requiredKeyCount} required source keys; ${counts.matchedCount} upstream and ${counts.retainedUpstreamCount} retained provenance keys, ${counts.nativeOverrideCount} explicit native overrides; ${Object.keys(names).length} exercise-name packs; ${counts.instructionExerciseCount} Chinese exercise instructions / ${counts.instructionStepCount} steps. Other languages and unvisited runtime views are not claimed complete.`);
}

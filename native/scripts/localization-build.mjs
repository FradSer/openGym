#!/usr/bin/env node
// SPDX-License-Identifier: AGPL-3.0-or-later
// Preserve authored translations; require source-derived English/Chinese coverage.
import fs from 'node:fs';
import path from 'node:path';
import {createHash} from 'node:crypto';
import {isDeepStrictEqual} from 'node:util';
import {pathToFileURL,fileURLToPath} from 'node:url';
import {validateCatalog} from './localization-check.mjs';

const root=path.resolve(path.dirname(fileURLToPath(import.meta.url)),'..');
const repo=path.dirname(root);
const hasHan=value=>/\p{Script=Han}/u.test(value);
const sha256=value=>createHash('sha256').update(value).digest('hex');
const isObject=value=>value!==null&&typeof value==='object'&&!Array.isArray(value);

function skipComment(source,start){
 if(source.startsWith('//',start)){
  const end=source.indexOf('\n',start+2);return end<0?source.length:end;
 }
 if(!source.startsWith('/*',start))return start;
 let depth=1,index=start+2;
 while(index<source.length&&depth){
  if(source.startsWith('/*',index)){depth++;index+=2;}
  else if(source.startsWith('*/',index)){depth--;index+=2;}
  else index++;
 }
 if(depth)throw Error('Unterminated Swift block comment');
 return index;
}

function stringOpening(source,start){
 let quote=start;
 while(source[quote]==='#')quote++;
 if(source[quote]!=='"')return null;
 const multiline=source.startsWith('"""',quote);
 return {hashes:source.slice(start,quote),multiline,width:quote-start+(multiline?3:1)};
}

function decodeSegment(value,hashes){
 const escape='\\'+hashes;
 let result='',index=0;
 const replacements={'0':'\0','t':'\t','n':'\n','r':'\r','"':'"',"'":"'",'\\':'\\'};
 while(index<value.length){
  if(!value.startsWith(escape,index)){result+=value[index++];continue;}
  index+=escape.length;
  const next=value[index++];
  if(Object.hasOwn(replacements,next)){result+=replacements[next];continue;}
  if(next==='\n'||next==='\r'){
   if(next==='\r'&&value[index]==='\n')index++;
   while(value[index]===' '||value[index]==='\t')index++;
   continue;
  }
  if(next==='u'&&value[index]==='{'){
   const end=value.indexOf('}',index+1),digits=value.slice(index+1,end);
   if(end<0||!/^([0-9a-f]{1,8})$/i.test(digits))throw Error('Invalid Swift Unicode escape');
   const scalar=Number.parseInt(digits,16);
   if(scalar>0x10ffff||(scalar>=0xd800&&scalar<=0xdfff))throw Error('Invalid Swift Unicode scalar');
   result+=String.fromCodePoint(scalar);index=end+1;continue;
  }
  throw Error('Unsupported Swift string escape: '+escape+next);
 }
 return result;
}

// A bounded lexer, not a type guesser: nested literals are separate real tokens.
export function scanSwiftLiterals(source){
 const literals=[],comments=[];
 function skip(index){
  const end=skipComment(source,index);
  if(end!==index)comments.push([index,end]);
  return end;
 }
 function prefix(start){
  const begin=Math.max(0,start-200),characters=source.slice(begin,start).split('');
  for(const [left,right]of comments)for(let index=Math.max(begin,left);index<Math.min(start,right);index++)characters[index-begin]=' ';
  return characters.join('');
 }
 function interpolation(start){
  let depth=1,index=start;
  while(index<source.length){
   const comment=skip(index);
   if(comment!==index){index=comment;continue;}
   const opening=stringOpening(source,index);
   if(opening){index=readString(index,opening).end;continue;}
   if(source[index]==='(')depth++;
   else if(source[index]===')'&&--depth===0)return index;
   index++;
  }
  throw Error('Unterminated Swift interpolation');
 }
 function readString(start,opening){
  const begin=start+opening.width,closing=(opening.multiline?'"""':'"')+opening.hashes;
  const escape='\\'+opening.hashes,parts=[],arguments_=[];
  let index=begin,segment=begin;
  while(index<source.length){
   if(source.startsWith(escape+'(',index)){
    parts.push(source.slice(segment,index));
    const argumentStart=index+escape.length+1,end=interpolation(argumentStart);
    arguments_.push(source.slice(argumentStart,end));index=end+1;segment=index;continue;
   }
   if(source.startsWith(escape,index)){index+=escape.length+1;continue;}
   if(source.startsWith(closing,index)){
    parts.push(source.slice(segment,index));
    const marker='\u{f0000}';
    if(parts.some(part=>part.includes(marker)))throw Error('Unsupported private-use sentinel in Swift string');
    let body=parts.join(marker);
    if(opening.multiline){
     const closingLine=source.slice(source.lastIndexOf('\n',index-1)+1,index);
     const indentation=/^[ \t]*$/.test(closingLine)?closingLine:'';
     body=body.replace(/^\r?\n/,'');
     if(indentation)body=body.split('\n').map(line=>line.startsWith(indentation)?line.slice(indentation.length):line).join('\n');
     body=body.replace(/\r?\n$/,'');
    }
    body=decodeSegment(body,opening.hashes);
    // String.LocalizationValue escapes literal percentages when interpolating.
    const key=arguments_.length?body.replaceAll('%','%%').replaceAll(marker,'%@'):body;
    const token={start,end:index+closing.length,line:source.slice(0,start).split('\n').length,
     key,arguments:arguments_,prefix:prefix(start)};
    literals.push(token);return token;
   }
   index++;
  }
  throw Error('Unterminated Swift string');
 }
 let index=0;
 while(index<source.length){
  const comment=skip(index);
  if(comment!==index){index=comment;continue;}
  const opening=stringOpening(source,index);
  index=opening?readString(index,opening).end:index+1;
 }
 return literals.sort((a,b)=>a.start-b.start);
}

function swiftFiles(directory){
 return fs.readdirSync(directory,{withFileTypes:true}).flatMap(entry=>{
  const file=path.join(directory,entry.name);
  return entry.isDirectory()?swiftFiles(file):entry.isFile()&&entry.name.endsWith('.swift')?[file]:[];
 }).sort();
}

function parseOptions(args){
 let checkOnly=false,upstream,extractPath;
 for(let index=0;index<args.length;index++){
  const arg=args[index];
  if(arg==='--check')checkOnly=true;
  else if(arg==='--extract-path'){
   if(extractPath||!args[index+1]||args[index+1].startsWith('--'))throw Error('--extract-path requires exactly one path');
   extractPath=path.resolve(args[++index]);
  }else if(arg.startsWith('--'))throw Error('Unknown option: '+arg);
  else if(upstream)throw Error('Only one upstream repository path is allowed');
  else upstream=path.resolve(arg);
 }
 return {checkOnly,upstream:upstream??repo,extractPath};
}

function extractionFiles(location){
 const stat=fs.statSync(location);
 if(stat.isFile())return [location];
 if(!stat.isDirectory())throw Error('Compiler extraction path is not a file or directory');
 return fs.readdirSync(location,{withFileTypes:true}).flatMap(entry=>{
  const file=path.join(location,entry.name);
  return entry.isDirectory()?extractionFiles(file):entry.isFile()&&entry.name.endsWith('.stringsdata')?[file]:[];
 }).sort();
}

export function compilerFacts(location,allowedSources){
 if(!location)return [];
 const result=[];
 for(const file of extractionFiles(location)){
  const value=JSON.parse(fs.readFileSync(file,'utf8'));
  if(isObject(value)&&value.source==='ExtractedAppShortcutsMetadata'&&isObject(value.tables)&&!Object.hasOwn(value.tables,'Localizable'))continue;
  if(!isObject(value)||value.version!==1||typeof value.source!=='string'||!isObject(value.tables))throw Error('Unsupported compiler stringsdata schema: '+file);
  const source=path.resolve(value.source);
  if(!allowedSources.has(source))continue;
  const entries=value.tables.Localizable??[];
  if(!Array.isArray(entries))throw Error('Invalid Localizable compiler table: '+file);
  for(const entry of entries){
   if(!isObject(entry)||typeof entry.key!=='string'||!entry.key.trim())throw Error('Invalid compiler localization key: '+file);
   result.push({key:entry.key,source,line:entry.location?.startingLine??null,extractionFile:file});
  }
 }
 return result;
}

const localizedContext=/(?:NativeLocalization\.(?:lookup|string)|GymLocalization\.string|LocalizedStringKey|LocalizedStringResource|Text|Label|Section|Button|NavigationLink|Toggle|Picker|ContentUnavailableView|TextField|SecureField|ProgressView|LabeledContent|\.navigationTitle|\.nativeNavigationTitle|\.nativeSearchable|\.alert|\.confirmationDialog|\.accessibilityLabel|\.accessibilityHint)\s*\(\s*$|\.nativeSearchable\s*\([^;]*\bprompt:\s*$/;
const stringHelper=/(?:NativeLocalization|GymLocalization)\.string\s*\(\s*$/;
const semanticKey=/^[a-z][A-Za-z0-9]*(?:\.[A-Za-z0-9_]+)+(?:\s|$)/;

// These app-owned vocabularies resolve dynamic keys. Their source declarations,
// rather than arbitrary catalogue entries or user data, define the closed set.
function closedVocabulary(file,source,literals){
 const sourceFile=path.relative(repo,file).split(path.sep).join('/');
 if(path.basename(file)==='NativeLocalization.swift'){
  const declaration=/\b(?:let|var)\s+taxonomyTerms\s*:\s*Set\s*<\s*String\s*>\s*=\s*\[/g;
  const matches=[...source.matchAll(declaration)];
  if(matches.length!==1)throw Error('Expected one source taxonomyTerms set');
  const start=matches[0].index+matches[0][0].length;
  const tokens=new Map(literals.map(token=>[token.start,token]));
  const terms=[];
  let index=start;
  for(;index<source.length;){
   const comment=skipComment(source,index);
   if(comment!==index){index=comment;continue;}
   if(source[index]===']')break;
   if(/[\s,]/.test(source[index])){index++;continue;}
   const token=tokens.get(index);
   if(!token||token.arguments.length||!token.key.trim()||token.key!==token.key.toLowerCase())throw Error('taxonomyTerms must remain an explicit lowercase string set');
   terms.push(token.key);index=token.end;
  }
  if(index===source.length||!terms.length||new Set(terms).size!==terms.length)throw Error('Invalid or duplicate source taxonomy terms');
  return [{name:'taxonomyTerms',sourceFile,sourceCount:terms.length,
   keys:terms.map(term=>'taxonomy.'+term.replaceAll(' ','_'))}];
 }
 if(path.basename(file)==='PlanTransfer.swift'){
  const tokens=literals.filter(token=>/\b(?:let|var)\s+starterSource\s*=\s*$/.test(token.prefix));
  if(tokens.length!==1||tokens[0].arguments.length)throw Error('Expected one literal starterSource JSON document');
  const definitions=JSON.parse(tokens[0].key),names=[];
  if(!isObject(definitions)||!Object.keys(definitions).length)throw Error('Invalid starterSource document');
  for(const plan of Object.values(definitions)){
   if(!isObject(plan)||!Array.isArray(plan.routines))throw Error('Invalid source starter routines');
   for(const routine of plan.routines){
    if(!Array.isArray(routine)||typeof routine[1]!=='string'||!routine[1].trim())throw Error('Invalid source starter routine name');
    names.push(routine[1]);
   }
  }
  if(!names.length)throw Error('No source starter routine names');
  return [{name:'starterSource.routines[1]',sourceFile,sourceCount:names.length,keys:[...new Set(names)]}];
 }
 return [];
}

export function sourceInventory(sources,catalogKeys,facts=[]){
 const required=new Map(),chinese=new Map(),interpolated=[],helperNeedsCompiler=[],sourceClosedVocabularies=[];
 const add=(map,key,file)=>{const files=map.get(key)??new Set();files.add(file);map.set(key,files);};
 const factsByLocation=new Set(facts.filter(fact=>fact.line!==null).map(fact=>fact.source+':'+fact.line));
 for(const [file,fullSource]of sources){
  // This generated catalogue contains source-language exercise data, not UI keys.
  const marker=path.basename(file)==='ExerciseCatalogue.swift'?fullSource.search(/private\s+static\s+(?:let|var)\s+source\b/):-1;
  const source=marker>=0?fullSource.slice(0,marker):fullSource;
  const literals=scanSwiftLiterals(source);
  for(const vocabulary of closedVocabulary(file,source,literals)){
   for(const key of vocabulary.keys)add(required,key,vocabulary.sourceFile);
   sourceClosedVocabularies.push({...vocabulary,keyCount:vocabulary.keys.length});
  }
  for(const token of literals){
   const displayFile=path.relative(repo,file).split(path.sep).join('/');
   if(!token.arguments.length){
    if(hasHan(token.key)){add(chinese,token.key,displayFile);add(required,token.key,displayFile);}
    else if(token.key.trim()&&(catalogKeys.has(token.key)||(semanticKey.test(token.key)&&localizedContext.test(token.prefix))))add(required,token.key,displayFile);
    continue;
   }
   if(stringHelper.test(token.prefix)&&token.arguments.every(argument=>/^\s*String\s*(?:\.init\s*)?\(/.test(argument))){
    add(required,token.key,displayFile);
   }else if(localizedContext.test(token.prefix)||stringHelper.test(token.prefix)){
    const item={file:displayFile,line:token.line,context:stringHelper.test(token.prefix)?'helper':'SwiftUI; compiler determines argument types'};
    interpolated.push(item);
    if(stringHelper.test(token.prefix)&&!factsByLocation.has(file+':'+token.line))helperNeedsCompiler.push(item);
   }
  }
 }
 for(const fact of facts)add(required,fact.key,path.relative(repo,fact.source).split(path.sep).join('/'));
 const sorted=map=>Object.fromEntries([...map].sort(([a],[b])=>a.localeCompare(b,'en')).map(([key,files])=>[key,[...files].sort()]));
 return {requiredKeys:sorted(required),chineseCandidates:chinese,compilerOnlyInterpolations:interpolated,helperNeedsCompiler,sourceClosedVocabularies};
}

async function main(){
 const {checkOnly,upstream,extractPath}=parseOptions(process.argv.slice(2));
 const catalogPath=path.join(root,'iOS/Resources/Localizable.xcstrings'),coveragePath=path.join(root,'docs/localization-coverage.json');
 const previousCatalog=JSON.parse(fs.readFileSync(catalogPath,'utf8'));
 const previousCoverage=JSON.parse(fs.readFileSync(coveragePath,'utf8'));
 const src=path.join(upstream,'frontend/src');
 const {LANGS,derivePack}=await import(pathToFileURL(path.join(src,'lib/i18n-core.js')));
 const packs={en:{}};
 for(const file of fs.readdirSync(path.join(src,'locales')).filter(file=>file.endsWith('.js')).sort())packs[file.slice(0,-3)]=(await import(pathToFileURL(path.join(src,'locales',file)))).default;
 packs['de-CH']=derivePack('de-CH',packs.de);
 const sources=new Map([...swiftFiles(path.join(root,'iOS/OpenGymNative')),...swiftFiles(path.join(root,'Sources/OpenGymCore'))].map(file=>[path.resolve(file),fs.readFileSync(file,'utf8')]));
 const facts=compilerFacts(extractPath,new Set(sources.keys()));
 const inventory=sourceInventory(sources,new Set(Object.keys(previousCatalog.strings)),facts);
 const reverse=new Map();
 for(const [english,chinese]of Object.entries(packs.zh)){
  if(typeof chinese!=='string'||/\{\d+\}/.test(chinese))continue;
  const keys=reverse.get(chinese)??[];keys.push(english);reverse.set(chinese,keys);
 }
 const appleLanguage=id=>id==='zh'?'zh-Hans':id==='zh-TW'?'zh-Hant':id;
 const strings={},matched=[],unmatched=[],ambiguous=[];
 const priorProvenance=new Map([...(previousCoverage.matched??[]),...(previousCoverage.retainedUpstream??[])].map(item=>[item.text,item]));
 const overrides=previousCoverage.nativeOverrides??[];
 const overrideMap=new Map(overrides.map(item=>[item.text,item]));
 for(const [chinese,files]of [...inventory.chineseCandidates].sort(([a],[b])=>a.localeCompare(b,'en'))){
  const originals=reverse.get(chinese),existing=previousCatalog.strings[chinese];
  if(!originals){unmatched.push({text:chinese,files:[...files],translated:!!existing?.localizations?.en});continue;}
  if(originals.length!==1){ambiguous.push({text:chinese,sourceKeys:originals,files:[...files],translated:!!existing?.localizations?.en});continue;}
  const source=originals[0],override=overrideMap.get(chinese),localizations={};
  if(existing&&(existing.localizations?.en?.stringUnit?.value!==(override?.english??source)||existing.localizations?.['zh-Hans']?.stringUnit?.value!==chinese)){
   unmatched.push({text:chinese,files:[...files],translated:!!existing.localizations?.en,reason:'Authored native translation retained; not newly claimed as an exact upstream match'});continue;
  }
  for(const lang of Object.keys(LANGS)){
   const value=lang==='en'?source:packs[lang]?.[source];
   if(typeof value!=='string'||/\{\d+\}/.test(value))continue;
   localizations[appleLanguage(lang)]={stringUnit:{state:'translated',value}};
  }
  strings[chinese]={comment:`Exact upstream UI key: ${source}`,extractionState:'manual',localizations};
  matched.push({text:chinese,sourceKey:source,locales:Object.keys(existing?.localizations??localizations),files:[...files]});
 }
 const names={};
 for(const file of fs.readdirSync(path.join(src,'exercise-names')).filter(file=>file.endsWith('.js')).sort()){
  const pack=(await import(pathToFileURL(path.join(src,'exercise-names',file)))).default;
  if(!isObject(pack)||Object.values(pack).some(value=>typeof value!=='string'||!value.trim()))throw Error('Invalid exercise names: '+file);
  names[file.slice(0,-3)]=pack;
 }
 if(names.de)names['de-CH']=derivePack('de-CH',names.de);
 const instructionSource=path.join(src,'instr/zh.js');
 const instructions={zh:(await import(pathToFileURL(instructionSource))).default};
 const mergedStrings={...strings,...previousCatalog.strings};
 const matchedKeys=new Set(matched.map(item=>item.text));
 const report={sourceCommit:previousCoverage.sourceCommit,
  staticChineseCandidates:inventory.chineseCandidates.size,matchedCount:matched.length,ambiguousCount:ambiguous.length,unmatchedCount:unmatched.length,
  matched,ambiguous,unmatched,retainedUpstream:[...priorProvenance.values()].filter(item=>!matchedKeys.has(item.text)&&Object.hasOwn(mergedStrings,item.text)),nativeOverrides:overrides,
  requiredKeys:inventory.requiredKeys,sourceClosedVocabularies:inventory.sourceClosedVocabularies,compilerOnlyInterpolations:inventory.compilerOnlyInterpolations,
  compilerExtraction:{path:extractPath??null,keyCount:facts.length,sourceCount:new Set(facts.map(item=>item.source)).size},
  sourceHashes:Object.fromEntries([...sources].map(([file,value])=>[path.relative(repo,file).split(path.sep).join('/'),sha256(value)])),
  exerciseNameCounts:Object.fromEntries(Object.entries(names).map(([language,pack])=>[language,Object.keys(pack).length])),
  exerciseInstructions:{source:path.relative(upstream,instructionSource).split(path.sep).join('/'),sourceSHA256:sha256(fs.readFileSync(instructionSource)),exercises:Object.keys(instructions.zh).length,steps:Object.values(instructions.zh).reduce((sum,steps)=>sum+(Array.isArray(steps)?steps.length:0),0)}};
 const catalog={...previousCatalog,sourceLanguage:'zh-Hans',strings:mergedStrings,version:'1.0'};
 const missingRequiredKeys=Object.keys(report.requiredKeys).filter(key=>!Object.hasOwn(catalog.strings,key));
 if(missingRequiredKeys.length||inventory.helperNeedsCompiler.length){
  console.error(JSON.stringify({missingRequiredKeys,helperNeedsCompiler:inventory.helperNeedsCompiler},null,2));
  throw Error(`Missing ${missingRequiredKeys.length} source keys; ${inventory.helperNeedsCompiler.length} helper interpolations need explicit String arguments or --extract-path compiler facts`);
 }
 const counts=validateCatalog(catalog,report,names,instructions);
 for(const [key,value]of Object.entries(previousCatalog.strings))if(JSON.stringify(catalog.strings[key])!==JSON.stringify(value))throw Error('Existing translation changed: '+key);
 if(checkOnly){
  for(const [file,expected]of [['ExerciseNames.json',names],['ExerciseInstructions.json',instructions]]){
   const resource=path.join(root,'iOS/Resources',file);
   if(!fs.existsSync(resource)||!isDeepStrictEqual(JSON.parse(fs.readFileSync(resource,'utf8')),expected))throw Error('Bundled '+file+' differs from its upstream source; regenerate the resources');
  }
 }
 if(!checkOnly){
  const out=path.join(root,'iOS/Resources');
  fs.writeFileSync(catalogPath,JSON.stringify(catalog,null,2)+'\n');
  fs.writeFileSync(path.join(out,'ExerciseNames.json'),JSON.stringify(names)+'\n');
  fs.writeFileSync(path.join(out,'ExerciseInstructions.json'),JSON.stringify(instructions)+'\n');
  fs.writeFileSync(coveragePath,JSON.stringify(report,null,2)+'\n');
 }
 console.log(JSON.stringify({checkOnly,...counts,existingKeysPreserved:Object.keys(previousCatalog.strings).length,
  staticChineseCandidates:report.staticChineseCandidates,ambiguousUpstreamMatches:ambiguous.length,nativeTranslatedWithoutUpstreamMatch:unmatched.length,
  compilerKeyFacts:facts.length,compilerOnlyInterpolations:report.compilerOnlyInterpolations.length,
  sourceClosedVocabularies:report.sourceClosedVocabularies.map(({name,sourceCount,keyCount})=>({name,sourceCount,keyCount})),exerciseNameCounts:report.exerciseNameCounts}));
}

if(process.argv[1]&&path.resolve(process.argv[1])===fileURLToPath(import.meta.url))await main();

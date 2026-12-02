import * as esbuild from 'esbuild';
import {createHash} from 'node:crypto';
import {readFileSync,writeFileSync,mkdirSync,existsSync} from 'node:fs';
import path from 'node:path';
import {fileURLToPath} from 'node:url';
const here=path.dirname(fileURLToPath(import.meta.url));
const game=path.resolve(here,'../godot');
const ios=process.argv[2]==='--ios';
const docs=ios?path.resolve(process.argv[3]):path.resolve(here,'../docs');
mkdirSync(docs,{recursive:true});
const primary=ios?readPrimaryBooks(path.resolve(here,'../ios/WordAction/Resources/primary.tsv')):[];
const shims={
  'node:fs':path.join(here,'./storage.mjs'),
  'node:path':path.join(here,'./path-shim.mjs'),
  'node:crypto':path.join(here,'./crypto-shim.mjs'),
};
await esbuild.build({entryPoints:[path.join(here,'entry.mjs')],bundle:true,format:'iife',platform:'browser',target:'es2022',minify:true,define:{WORD_ACTION_IOS:String(ios)},outfile:path.join(docs,'learning.js'),plugins:[{
 name:'native-to-browser-storage',setup(build){
  build.onResolve({filter:/^node:/},args=>({path:shims[args.path]??args.path}));
  build.onLoad({filter:/[\\/]bridge[\\/]session\.mjs$/},args=>{
    let code=readFileSync(args.path,'utf8').replace("import './loader.mjs';",'');
    const names=['duel','learning','expedition','data','words','growth','combat','notebook','audio','chars'];
    const files=['duel-engine','learning-core','expedition-core','expedition-data','words','growth-core','combat-skills','notebook-data','audio-library-data','character-data'];
    code=code.replace(/const root = [\s\S]*?\.map\(name => import\(root \+ name \+ '\.ts'\)\)\);/,names.map((n,i)=>`import * as ${n} from '../legacy/packages/client/src/academy/${files[i]}.ts';`).join('\n'));
    return {contents:code,loader:'js',resolveDir:path.dirname(args.path)};
  });
  build.onLoad({filter:/[\\/]bridge[\\/]wordbooks\.mjs$/},args=>{
    let code=readFileSync(args.path,'utf8').replace("import {readFileSync} from 'node:fs';",'');
    const catalog=JSON.parse(readFileSync(path.join(game,'data/books/catalog.json'),'utf8'));
    const imports=[
      "import catalog from '../data/books/catalog.json';",
      "import archivedWords from '../data/books/archived-words.json';",
      ...catalog.map((book,i)=>`import pool${i} from '../data/books/${book.id}.json';`),
    ];
    const additional=primary.map(({id,name,words})=>({id,name,count:words.length}));
    const pools=primary.map(({id,words})=>`'${id}.json':${JSON.stringify(words)}`);
    const index=`'catalog.json':${ios?`[...${JSON.stringify(additional)},...catalog]`:'catalog'}`;
    const entries=[index,"'archived-words.json':archivedWords",...catalog.map((book,i)=>`'${book.id}.json':pool${i}`),...pools];
    code=code.replace(/const read=name=>[^\n]+/,()=>`const bundled={${entries.join(',')}};\nconst read=name=>bundled[name];`);
    return {contents:imports.join('\n')+'\n'+code,loader:'js',resolveDir:path.dirname(args.path)};
  });
 }}]});
const htmlFile=path.join(docs,'index.html');
if(existsSync(htmlFile)&&existsSync(path.join(docs,'index.js'))){
  const html=readFileSync(htmlFile,'utf8');
  const versioned=name=>`${name}?v=${createHash('sha256').update(readFileSync(path.join(docs,name))).digest('hex').slice(0,16)}`;
  const updated=html.replace(/const learningFile='learning\.js(?:\?v=[a-f0-9]+)?',engineFile='index\.js(?:\?v=[a-f0-9]+)?';/,
    () => `const learningFile='${versioned('learning.js')}',engineFile='${versioned('index.js')}';`);
  if(updated!==html)writeFileSync(htmlFile,updated);
}
console.log('Browser learning engine bundled from Godot gameplay source.');


function readPrimaryBooks(file){
  const topics=[],words=[],ids=new Set(),terms=new Set();
  let topic;
  for(const [row,line] of readFileSync(file,'utf8').split(/\r?\n/).entries()){
    if(!line.trim())continue;
    const [key,name,symbol,...extra]=line.split('\t').map(field=>field.trim());
    if(key.startsWith('@')&&/^@[a-z]+$/.test(key)&&name&&symbol&&!extra.length&&!ids.has(key)){
      ids.add(key);
      topic={id:'primary-'+key.slice(1),name,words:[]};
      topics.push(topic);
    }else if(topic&&!key.startsWith('@')&&key&&name&&symbol===undefined&&!terms.has(key.toLowerCase())){
      terms.add(key.toLowerCase());
      const word={id:'primary:'+key.toLowerCase(),word:key,meaning:name,pack:'primary',example:'',translation:'',frequency:2001+words.length};
      topic.words.push(word);
      words.push(word);
    }else throw Error(`小学词库第 ${row+1} 行格式有误。`);
  }
  if(!topics.length||topics.some(topic=>topic.words.length<4))throw Error('小学词库主题缺少词条。');
  return [{id:'primary',name:'小学总词库',words},...topics];
}

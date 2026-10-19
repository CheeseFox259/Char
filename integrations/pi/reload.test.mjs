// Optional real-Pi same-process migration/reload check. No model or user config.
import assert from 'node:assert/strict';
import {mkdtemp,mkdir,writeFile,readFile,rm,readdir} from 'node:fs/promises';
import {tmpdir} from 'node:os';import {join,resolve} from 'node:path';
import {pathToFileURL} from 'node:url';import {execFileSync} from 'node:child_process';
import {createConnection} from 'node:net';import {createInterface} from 'node:readline';
const base=resolve(process.argv[2] || process.env.CHAR_PI_PACKAGE || '');
assert(process.argv[2] || process.env.CHAR_PI_PACKAGE,'Provide installed Pi package path');
const root=await mkdtemp(join(tmpdir(),'char-pi-reload-'));
const previousHome=process.env.HOME;let runner,socket;
try {
  process.env.HOME=root;
  const loader=await import(pathToFileURL(join(base,'dist/core/extensions/loader.js')));
  const {ExtensionRunner}=await import(pathToFileURL(join(base,'dist/core/extensions/runner.js')));
  const {SessionManager}=await import(pathToFileURL(join(base,'dist/core/session-manager.js')));
  const extension=join(root,'agent/extensions/char'),events=join(root,'events'),feedback=join(root,'feedback');
  await mkdir(extension,{recursive:true});
  await writeFile(join(extension,'package.json'),JSON.stringify({name:'char-pi-observer',type:'module',version:'0.1.0'}));
  await writeFile(join(extension,'index.js'),'import {createCharExtension} from "./observer.mjs";export default createCharExtension();');
  await writeFile(join(extension,'observer.mjs'),"export function createCharExtension(){return pi=>pi.on('session_start',()=> 'old')}");
  const discover=()=>loader.discoverAndLoadExtensions([],root,join(root,'agent'));
  let loaded=await discover();assert.equal(loaded.errors.length,0);assert.equal(loaded.extensions.length,1);
  assert.equal(loaded.extensions[0].handlers.get('session_start')[0](),'old');
  const packagePath=resolve('integrations/pi/packages/pi.charintegration');
  execFileSync('python3',['-B',join(packagePath,'install.py'),'--extension-dir',extension,'--hook-binary','/usr/bin/true','--events-file',events,'--feedback-directory',feedback]);
  assert(!(await readdir(extension)).includes('index.js'));
  const frames=[];let seq=0;
  async function wait(predicate){const until=Date.now()+2000;while(Date.now()<until){const index=frames.findIndex(predicate);if(index>=0)return frames.splice(index,1)[0];await new Promise(r=>setTimeout(r,5));}throw Error('Reload did not produce pending feedback');}
  const ui={select(_title,_choices,opts){return new Promise(r=>opts.signal.addEventListener('abort',()=>r(undefined),{once:true}));},notify(){}};
  for(const title of ['选择','After same-process reload']) {
    if(title!=='选择') {
      const file=join(extension,'feedback-bridge.ts');
      const before=await readFile(file,'utf8'),after=before.replace("'选择'","'After same-process reload'");
      assert.notEqual(before,after,'transitive reload fixture was not changed');await writeFile(file,after);
    }
    loader.clearExtensionCache();loaded=await discover();
    assert.equal(loaded.errors.length,0,JSON.stringify(loaded.errors));assert.equal(loaded.extensions.length,1);
    const manager=SessionManager.inMemory(root);
    runner=new ExtensionRunner(loaded.extensions,loaded.runtime,root,manager,{});
    const errors=[];runner.onError(e=>errors.push(e));runner.setUIContext(ui,'tui');
    await runner.emit({type:'session_start',reason:'reload'});await runner.emit({type:'agent_start'});
    const original=runner.createContext().ui.select('Choose a color',['Blue','Red']);
    const markers=(await readdir(feedback)).filter(n=>n.endsWith('.sock.json'));assert.equal(markers.length,1,'reload duplicated endpoint');
    const metadata=JSON.parse(await readFile(join(feedback,markers[0]),'utf8'));
    socket=createConnection(metadata.socketPath);await new Promise((r,j)=>{socket.once('connect',r);socket.once('error',j);});
    createInterface({input:socket}).on('line',l=>frames.push(JSON.parse(l)));
    socket.write(JSON.stringify({id:'subscribe',token:metadata.token,method:'subscribe'})+'\n');
    const form=(await wait(f=>f.feedback)).feedback;assert.equal(form.title,title,'reload kept the old imported bridge');
    const id='submit-'+(++seq);socket.write(JSON.stringify({id,token:metadata.token,method:'feedback.submit',params:{nativeID:form.nativeID,requestID:form.requestID,revision:form.revision,submissionID:id,answers:{answer:{selected:['0']}}}})+'\n');
    assert.equal((await wait(f=>f.id===id)).result.status,'accepted');assert.equal(await original,'Blue');
    socket.destroy();socket=undefined;await runner.emit({type:'session_shutdown',reason:'reload'});runner=undefined;frames.length=0;
    assert.deepEqual(await readdir(feedback),[]);assert.deepEqual(errors,[]);
  }
  console.log('Pi same-process reload: legacy ESM → installed TS graph → transitive bridge update; one live endpoint and original answer delivered on both reloads');
} finally {
  socket?.destroy();await runner?.emit({type:'session_shutdown',reason:'quit'});
  process.env.HOME=previousHome;await rm(root,{recursive:true,force:true});
}

// Original installed extensions, real Pi loader/runner, production Char package.
// Requires explicit paths; runs isolated HOME/cwd and NEVER executes bash.
import assert from 'node:assert/strict';
import {mkdtemp,writeFile,readFile,rm,readdir} from 'node:fs/promises';
import {tmpdir} from 'node:os';import {join,resolve} from 'node:path';import {pathToFileURL} from 'node:url';
import {spawn} from 'node:child_process';import {createInterface} from 'node:readline';
const [piRoot,questionnaireFile,questionFile,guardRoot]=process.argv.slice(2).map(p=>resolve(p));
assert(piRoot&&questionnaireFile&&questionFile&&guardRoot,'Provide Pi package, questionnaire.ts, question.ts and pi-guardrails package');
const root=await mkdtemp(join(tmpdir(),'char-pi-original-custom-'));
const oldHome=process.env.HOME,oldCwd=process.cwd();let adapter;const runners=[];
try {
  process.env.HOME=root;process.chdir(root);
  const {loadExtensions}=await import(pathToFileURL(join(piRoot,'dist/core/extensions/loader.js')));
  const {ExtensionRunner}=await import(pathToFileURL(join(piRoot,'dist/core/extensions/runner.js')));
  const {SessionManager}=await import(pathToFileURL(join(piRoot,'dist/core/session-manager.js')));
  const packagePath=join(oldCwd,'integrations/pi/packages/pi.charintegration');
  const config={eventsFile:join(root,'events'),feedbackDirectory:join(root,'feedback')};
  const entry=join(root,'index.mjs');await writeFile(entry,`import {createCharExtension} from ${JSON.stringify(pathToFileURL(join(packagePath,'observer.mjs')).href)};export default createCharExtension(${JSON.stringify(config)});`);
  const frames=[];let error='';let sequence=0;
  adapter=spawn('python3',['-B',join(packagePath,'adapter.py')],{env:{...process.env,CHAR_PLUGIN_CONFIG:JSON.stringify({feedbackDirectory:config.feedbackDirectory}),CHAR_HOOK_EVENTS:config.eventsFile},stdio:['pipe','pipe','pipe']});
  adapter.stderr.on('data',data=>{error+=data;});
  createInterface({input:adapter.stdout}).on('line',line=>frames.push(JSON.parse(line)));
  async function wait(predicate){const until=Date.now()+3500;while(Date.now()<until){const index=frames.findIndex(predicate);if(index>=0)return frames.splice(index,1)[0];await new Promise(r=>setTimeout(r,10));}throw Error('No native feedback/receipt: '+error);}
  async function request(method,params={}){const id='r'+(++sequence);adapter.stdin.write(JSON.stringify({version:1,id,method,params})+'\n');return wait(f=>f.id===id);}
  await request('hello');await request('start');
  const theme={fg:(_c,s)=>s,bg:(_c,s)=>s,bold:s=>s};
  async function session(){
    const loaded=await loadExtensions([entry,questionnaireFile,questionFile,join(guardRoot,'extensions/permission-gate/index.ts')],root);
    assert.equal(loaded.errors.length,0,JSON.stringify(loaded.errors));
    const manager=SessionManager.inMemory(root);
    const runner=new ExtensionRunner(loaded.extensions,loaded.runtime,root,manager,{});runners.push(runner);
    const errors=[];runner.onError(e=>errors.push(e));let done,selectDone,selectOptions,slot,aborts=0,customClosed=0,rpcCustom=false;
    runner.abortFn=()=>aborts++;
    runner.setUIContext({custom(factory){if(rpcCustom)return Promise.resolve(undefined);slot='custom';return new Promise(resolve=>{done=result=>{customClosed++;slot=undefined;resolve(result);};factory({terminal:{rows:40,columns:100},requestRender(){}},theme,{},done);});},select(_title,options,opts){slot='select';selectOptions=options;return new Promise(resolve=>{selectDone=result=>{slot=undefined;resolve(result);};opts?.signal?.addEventListener('abort',()=>selectDone(undefined),{once:true});});},notify(){}},'tui');
    await runner.emit({type:'session_start'});await runner.emit({type:'agent_start'});
    async function ask(name,args){const id='original-'+(++sequence);await runner.emitToolCall({type:'tool_call',toolName:name,toolCallId:id,input:args});await runner.emit({type:'tool_execution_start',toolName:name,toolCallId:id,args});const native=runner.getToolDefinition(name).execute(id,args,new AbortController().signal,()=>{},runner.createContext());return {native,id};}
    return {runner,manager,ask,errors,get done(){return done;},get selectDone(){return selectDone;},get selectOptions(){return selectOptions;},get slot(){return slot;},set rpcCustom(value){rpcCustom=value;},get aborts(){return aborts;},get customClosed(){return customClosed;}};
  }
  const one=await session();
  async function feedback(session){return (await wait(f=>f.feedback?.nativeID===session.manager.getSessionId())).feedback;}
  async function submit(f,answers,id='submit-'+(++sequence)){return (await request('feedback.submit',{nativeID:f.nativeID,requestID:f.requestID,revision:f.revision,submissionID:id,answers})).result;}
  const questions=[{id:'color',prompt:'Choose color',options:[{value:'blue',label:'Blue',description:'Calm'},{value:'red',label:'Red'}]}, {id:'note',prompt:'Extra detail',options:[],allowOther:true}];
  let call=await one.ask('questionnaire',{questions});let form=await feedback(one);
  assert.equal(form.kind,'questionnaire');assert(form.title);assert.deepEqual(form.questions.map(q=>q.id),['color','note']);
  const answers={color:{selected:['0'],text:'because calm'},note:{selected:[],text:'Extra detail'}};
  const receipt=await submit(form,answers,'multi-answer');assert.equal(receipt.status,'accepted');
  const result=await call.native;
  assert.deepEqual(result.details.answers,[{id:'color',value:'Blue because calm',label:'Blue because calm',wasCustom:true,index:1},{id:'note',value:'Extra detail',label:'Extra detail',wasCustom:true,index:1}]);
  assert.equal(result.details.cancelled,false);assert.equal(one.customClosed,1);
  assert.equal((await submit(form,answers,'multi-answer')).status,'accepted');
  assert.equal((await submit(form,answers,'new-id')).status,'expired');
  await one.runner.emit({type:'tool_execution_end',toolName:'questionnaire',toolCallId:call.id});
  call=await one.ask('question',{question:'Pick one',options:[{label:'Blue'},{label:'Red'}]});form=await feedback(one);
  assert.equal(form.questions[0].allowsSupplement,true);
  assert.equal((await submit(form,{answer:{selected:['0'],text:'extra'}})).status,'accepted');
  assert.deepEqual((await call.native).details,{question:'Pick one',options:['Blue','Red'],answer:'Blue extra',wasCustom:true});
  await one.runner.emit({type:'tool_execution_end',toolName:'question',toolCallId:call.id});
  call=await one.ask('questionnaire',{questions:[questions[0]]});form=await feedback(one);
  one.done({questions:[{...questions[0],label:'Q1',allowOther:true}],answers:[{id:'color',value:'red',label:'Red',wasCustom:false,index:2}],cancelled:false});await call.native;
  assert.equal((await submit(form,{color:{selected:['0']}})).status,'externallyAnswered');
  await one.runner.emit({type:'tool_execution_end',toolName:'questionnaire',toolCallId:call.id});
  // Two live original sessions keep separate request identity and callback.
  const two=await session();
  const a=await one.ask('questionnaire',{questions:[questions[0]]});const b=await two.ask('questionnaire',{questions:[questions[0]]});
  const fa=await feedback(one),fb=await feedback(two);assert.notEqual(fa.nativeID,fb.nativeID);
  assert.equal((await submit(fa,{color:{selected:['0']}})).status,'accepted');
  assert.equal((await submit(fb,{color:{selected:['1']}})).status,'accepted');
  assert.equal((await a.native).details.answers[0].value,'blue');assert.equal((await b.native).details.answers[0].value,'red');
  await one.runner.emit({type:'tool_execution_end',toolName:'questionnaire',toolCallId:a.id});await two.runner.emit({type:'tool_execution_end',toolName:'questionnaire',toolCallId:b.id});
  // Pi shares one editor container across generic and custom dialogs. A stale
  // remote callback must never hide the replacement dialog in either direction.
  let originalSelect=one.runner.createContext().ui.select('Original select',['Blue','Red']);
  let oldForm=await feedback(one),oldSelectDone=one.selectDone;
  call=await one.ask('questionnaire',{questions:[questions[0]]});
  let replacementDone=one.done;
  assert.equal((await submit(oldForm,{answer:{selected:['0']}})).status,'expired');
  assert.equal(one.slot,'custom','expired select aborted the replacement custom UI');
  replacementDone({questions:[{...questions[0],label:'Q1',allowOther:true}],answers:[],cancelled:true});
  await call.native;oldSelectDone('Red');assert.equal(await originalSelect,'Red','expired wrapper stranded the original native caller');
  await one.runner.emit({type:'tool_execution_end',toolName:'questionnaire',toolCallId:call.id});
  call=await one.ask('questionnaire',{questions:[questions[0]]});oldForm=await feedback(one);
  const oldCustomDone=one.done,closedBeforeReplacement=one.customClosed;
  originalSelect=one.runner.createContext().ui.select('Replacement select',['Blue','Red']);
  assert.equal((await submit(oldForm,{color:{selected:['0']}})).status,'expired');
  assert.equal(one.slot,'select','expired custom callback closed replacement select');
  assert.equal(one.customClosed,closedBeforeReplacement);
  one.selectDone('Blue');assert.equal(await originalSelect,'Blue');
  oldCustomDone({questions:[{...questions[0],label:'Q1',allowOther:true}],answers:[],cancelled:true});await call.native;
  await one.runner.emit({type:'tool_execution_end',toolName:'questionnaire',toolCallId:call.id});
  // Guardrails' RPC fallback offers a persistent session grant. Keep that menu
  // exclusively native instead of exposing it as a generic Char questionnaire.
  one.rpcCustom=true;
  const fallbackGate=one.runner.emitToolCall({type:'tool_call',toolName:'bash',toolCallId:'rpc-fallback',input:{command:'rm -rf ./char-fixture-only'}});
  for(let n=0;n<100&&one.slot!=='select';n++)await new Promise(r=>setTimeout(r,10));
  assert.equal(one.slot,'select');assert(one.selectOptions.includes('Allow for session'));
  assert(!frames.some(f=>f.feedback?.nativeID===one.manager.getSessionId()),'RPC permission fallback leaked a persistent grant into Char');
  one.selectDone('Deny');assert.equal((await fallbackGate).block,true);one.rpcCustom=false;
  // This calls only native guardrail interception. No shell or deletion is run.
  for(const decision of ['deny','allow','deny','stop']){
    const gate=one.runner.emitToolCall({type:'tool_call',toolName:'bash',toolCallId:'danger-'+(++sequence),input:{command:'rm -rf ./char-fixture-only'}});
    const approval=await feedback(one);assert.equal(approval.kind,'approval');
    await request('feedback.check',{nativeID:approval.nativeID,requestID:approval.requestID,revision:approval.revision});
    assert.equal(frames.findLast(f=>f.event?.nativeID===approval.nativeID)?.event.reason,'approval','generic custom UI event overwrote native approval state');
    assert(approval.questions[0].prompt.includes('rm -rf ./char-fixture-only'));assert(approval.questions[0].prompt.includes(root));
    assert.deepEqual(approval.questions[0].options.map(o=>o.id),['allow','deny','stop']);assert.deepEqual(approval.questions[0].defaults,[]);
    assert.equal((await submit(approval,{decision:{selected:[decision]}})).status,'accepted');
    const native=await gate;
    if(decision==='allow')assert.equal(native,undefined);else assert.equal(native.block,true);
  }
  assert.equal(one.aborts,1,'decline-and-stop did not reach original ctx.abort');
  // Native cancel wins; old Char answer cannot approve a completed request.
  const canceled=one.runner.emitToolCall({type:'tool_call',toolName:'bash',toolCallId:'cancel-native',input:{command:'rm -rf ./char-fixture-only'}});
  const pending=await feedback(one);one.done('deny');assert.equal((await canceled).block,true);
  assert.equal((await submit(pending,{decision:{selected:['allow']}})).status,'externallyAnswered');
  for(const state of [one,two])assert.deepEqual(state.errors,[]);
  for(const runner of runners)await runner.emit({type:'session_shutdown',reason:'quit'});runners.length=0;
  await request('stop');adapter.stdin.end();assert.equal(await new Promise(r=>adapter.once('exit',r)),0,error);adapter=null;
  assert.deepEqual(await readdir(config.feedbackDirectory),[]);
  const spool=await readFile(config.eventsFile,'utf8');assert(!spool.includes('char-fixture-only')&&!spool.includes('Extra detail'));
  console.log('Original custom extensions: multi-question, amended text, two sessions, mixed UI replacement, RPC grant fallback, native answer races, rm -rf guardrail allow-once/deny/stop, receipts and cleanup passed; NO commands executed');
} finally {
  adapter?.kill();for(const runner of runners)await runner.emit({type:'session_shutdown',reason:'quit'});
  process.chdir(oldCwd);process.env.HOME=oldHome;await rm(root,{recursive:true,force:true});
}

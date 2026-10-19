// Real installed interactive Pi CLI + original custom extensions + local model.
// Native guardrails reject the requested command; no shell deletion is allowed.
import assert from 'node:assert/strict';
import {createServer} from 'node:http';import {mkdtemp,mkdir,writeFile,rm} from 'node:fs/promises';
import {join,resolve} from 'node:path';import {tmpdir} from 'node:os';import {spawn,execFileSync} from 'node:child_process';import {createInterface} from 'node:readline';
const [binary,questionnaire,guardRoot]=process.argv.slice(2).map(p=>resolve(p));
assert(binary&&questionnaire&&guardRoot,'Provide pi CLI, questionnaire.ts, guardrails package');
const root=await mkdtemp(join(tmpdir(),'char-pi-tui-native-'));const children=[];const receipts=[];
let scenario='questionnaire';
const terminal = `import os,pty,subprocess,sys,signal,fcntl,termios,struct
master,slave=pty.openpty()
fcntl.ioctl(slave,termios.TIOCSWINSZ,struct.pack('HHHH',40,120,0,0))
child=subprocess.Popen(sys.argv[1:],stdin=slave,stdout=slave,stderr=slave,start_new_session=True)
os.close(slave)
def close(*_):
 try: os.killpg(child.pid,signal.SIGTERM)
 except ProcessLookupError: pass
 child.wait(timeout=3)
 sys.exit(0)
signal.signal(signal.SIGTERM,close)
try:
 while True:
  data=os.read(master,65536)
  if not data: break
  sys.stdout.buffer.write(data);sys.stdout.buffer.flush()
except OSError: pass
finally:
 os.close(master)
 if child.poll() is None: close()
sys.exit(child.wait())
`;
const server=createServer(async(req,res)=>{
  let body='';for await(const part of req)body+=part;const input=JSON.parse(body);const tool=input.messages.findLast(m=>m.role==='tool');
  res.writeHead(200,{'Content-Type':'text/event-stream'});
  const chunk=(delta,finish_reason=null)=>({id:'local-fixture',object:'chat.completion.chunk',created:1,model:'fixture',choices:[{index:0,delta,finish_reason}]});
  if(tool){receipts.push({scenario,content:tool.content});res.write('data: '+JSON.stringify(chunk({role:'assistant',content:'Original result received'}))+'\n\n');res.write('data: '+JSON.stringify(chunk({},'stop'))+'\n\n');}
  else{const args=scenario==='questionnaire'?{questions:[{id:'color',prompt:'Choose a color',options:[{value:'blue',label:'Blue'},{value:'red',label:'Red'}]},{id:'note',prompt:'Extra detail',options:[],allowOther:true}]}:{command:'rm -rf ./char-native-fixture-only'};
    res.write('data: '+JSON.stringify(chunk({role:'assistant',tool_calls:[{index:0,id:'original-'+scenario,type:'function',function:{name:scenario==='questionnaire'?'questionnaire':'bash',arguments:JSON.stringify(args)}}]}))+'\n\n');res.write('data: '+JSON.stringify(chunk({},'tool_calls'))+'\n\n');}
  res.end('data: [DONE]\n\n');
});
await new Promise(r=>server.listen(0,'127.0.0.1',r));
try{
  const agent=join(root,'agent');await mkdir(agent);await writeFile(join(agent,'models.json'),JSON.stringify({providers:{'char-local':{baseUrl:`http://127.0.0.1:${server.address().port}/v1`,api:'openai-completions',apiKey:'fixture',models:[{id:'fixture',name:'Fixture',reasoning:false,input:['text'],contextWindow:16384,maxTokens:1000,cost:{input:0,output:0,cacheRead:0,cacheWrite:0}}]}}}));
  await writeFile(join(agent,'settings.json'),JSON.stringify({retry:{enabled:false},cacheWarming:{enabled:false}}));
  const events=join(root,'events'),directory=join(root,'feedback');
  const packagePath=resolve('integrations/pi/packages/pi.charintegration');
  const installed=join(root,'char');
  execFileSync('python3',['-B',join(packagePath,'install.py'),'--extension-dir',installed,'--hook-binary','/usr/bin/true','--events-file',events,'--feedback-directory',directory]);
  const extension=join(installed,'index.ts');
  const adapter=spawn('python3',['-B',join(packagePath,'adapter.py')],{env:{...process.env,CHAR_HOOK_EVENTS:events,CHAR_PLUGIN_CONFIG:JSON.stringify({feedbackDirectory:directory})},stdio:['pipe','pipe','pipe']});children.push(adapter);
  const frames=[];let stderr='';let sequence=0;
  adapter.stderr.on('data',b=>stderr+=b);createInterface({input:adapter.stdout}).on('line',line=>frames.push(JSON.parse(line)));
  async function wait(predicate,description){const until=Date.now()+12000;while(Date.now()<until){const index=frames.findIndex(predicate);if(index>=0)return frames.splice(index,1)[0];await new Promise(r=>setTimeout(r,20));}throw Error('Native TUI timeout '+description+' '+stderr);}
  async function request(method,params={}){const id='r'+(++sequence);adapter.stdin.write(JSON.stringify({version:1,id,method,params})+'\n');return wait(f=>f.id===id,method);}
  await request('hello');await request('start');
  for(const kind of ['questionnaire','approval']){
    scenario=kind;
    const args=[binary,'--offline','--no-extensions','--no-skills','--no-prompt-templates','--no-themes','--no-context-files','--no-approve','--no-session','--extension',extension,'--extension',questionnaire,'--extension',join(guardRoot,'extensions/permission-gate/index.ts'),'--provider','char-local','--model','fixture','--tools',kind==='questionnaire'?'questionnaire':'bash','Run the local probe once.'];
    const pi=spawn('/usr/bin/python3',['-u','-c',terminal,...args],{cwd:root,detached:true,env:{...process.env,HOME:root,PI_CODING_AGENT_DIR:agent,PI_OFFLINE:'1',TERM:'xterm-256color',COLUMNS:'120',LINES:'40'},stdio:['pipe','pipe','pipe']});children.push(pi);
    let screen='';for(const stream of [pi.stdout,pi.stderr])stream.on('data',b=>{screen=(screen+b).slice(-12000);});
    let f;try{f=(await wait(f=>f.feedback?.kind===kind,kind)).feedback;}catch(error){throw Error(error.message+' '+screen);}
    const answers=kind==='questionnaire'?{color:{selected:['0'],text:'because calm'},note:{selected:[],text:'native custom reply'}}:{decision:{selected:['deny']}};
    const response=await request('feedback.submit',{nativeID:f.nativeID,requestID:f.requestID,revision:f.revision,submissionID:'native-'+kind,answers});assert.equal(response.result.status,'accepted');
    const until=Date.now()+8000;while(Date.now()<until&&!receipts.some(r=>r.scenario===kind))await new Promise(r=>setTimeout(r,20));
    const content=JSON.stringify(receipts.find(r=>r.scenario===kind)?.content);
    if(kind==='questionnaire')assert(content?.includes('Blue because calm')&&content.includes('native custom reply'),content);
    else assert(content?.includes('User denied dangerous command'),content);
    process.kill(-pi.pid,'SIGTERM');await new Promise(r=>pi.once('exit',r));children.splice(children.indexOf(pi),1);
  }
  await request('stop');adapter.stdin.end();assert.equal(await new Promise(r=>adapter.once('exit',r)),0);children.splice(children.indexOf(adapter),1);
  console.log('Real interactive Pi CLI: original custom questionnaire delivered amended choice plus supplement and separate text; original rm -rf guardrail denied and returned blocked result to local model; no deletion executed');
}finally{for(const child of children){try{if(child.spawnfile==='/usr/bin/python3')process.kill(-child.pid,'SIGTERM');else child.kill();}catch{}}await new Promise(r=>server.close(r));await rm(root,{recursive:true,force:true});}

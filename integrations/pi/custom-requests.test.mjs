import assert from 'node:assert/strict';
import {toolRequest,guardRequest,matchesFactory} from './custom-requests.mjs';
const request=toolRequest({toolName:'questionnaire',toolCallId:'native-one',args:{questions:[
  {id:'color',prompt:'Choose',options:[{value:'b',label:'Blue',description:'Calm'}]},
  {id:'text',prompt:'Explain',options:[],allowOther:true},
]}});
assert.deepEqual(request.form.questions.map(q=>q.id),['color','text']);
assert.deepEqual(request.answer({color:{selected:['0']},text:{text:' Explanation ',selected:[]}}),{
  questions:[{id:'color',prompt:'Choose',options:[{value:'b',label:'Blue',description:'Calm'}],label:'Q1',allowOther:true},
    {id:'text',prompt:'Explain',options:[],allowOther:true,label:'Q2'}],
  answers:[{id:'color',value:'b',label:'Blue',wasCustom:false,index:1},{id:'text',value:'Explanation',label:'Explanation',wasCustom:true,index:1}],cancelled:false,
});
for(const answers of [{color:{selected:['9']},text:{text:'note'}},{color:{selected:['0']}},{color:{selected:['0']},extra:{text:'note'}},{color:{selected:['0']},text:{text:'x'.repeat(32769)}}])assert.throws(()=>request.answer(answers));
assert(!matchesFactory(request,()=>{}),'an unknown custom UI must stay native');
assert.equal(toolRequest({toolName:'questionnaire',toolCallId:'parent',parentToolCallId:'child',args:{questions:[]}}),undefined);
assert.equal(toolRequest({toolName:'questionnaire',toolCallId:'bad',args:{questions:[{id:'x',prompt:'No options',options:[],allowOther:false}]}}),undefined);
assert.equal(toolRequest({toolName:'questionnaire',toolCallId:'bad',args:{questions:[{id:'x',prompt:'One',options:[]},{id:'x',prompt:'Two',options:[]}]}}),undefined);
const single=toolRequest({toolName:'question',toolCallId:'single',args:{question:'Pick',options:[{label:'Blue'}]}});
assert.deepEqual(single.answer({answer:{selected:['0']}}),{answer:'Blue',wasCustom:false,index:1});
assert.deepEqual(single.answer({answer:{text:'Blue amended'}}),{answer:'Blue amended',wasCustom:true});
assert.deepEqual(single.answer({answer:{selected:['0'],text:'because calm'}}),{answer:'Blue because calm',wasCustom:true});
assert.deepEqual(request.answer({color:{selected:['0'],text:'because calm'},text:{text:'note'}}).answers[0],{id:'color',value:'Blue because calm',label:'Blue because calm',wasCustom:true,index:1});
const noOther=toolRequest({toolName:'questionnaire',toolCallId:'no-other',args:{questions:[{id:'color',prompt:'Choose',options:[{value:'blue',label:'Blue'}],allowOther:false}]}});
assert.equal(noOther.form.questions[0].allowsSupplement,true);
assert.equal(noOther.answer({color:{selected:['0'],text:'extra'}}).answers[0].value,'Blue extra');
assert.throws(()=>noOther.answer({color:{text:'standalone'}}));
const opened={source:'guardrails',feature:'permissionGate',prompt:{kind:'permission',id:'original-guard'},action:{kind:'command',origin:'bash',command:'rm -rf ./fixture'},reason:'recursive deletion',context:{toolName:'bash',input:{command:'rm -rf ./fixture'}}};
const approval=guardRequest(opened,'/isolated');
assert(approval.form.questions[0].prompt.includes('rm -rf ./fixture'));
assert.deepEqual(approval.form.questions[0].options.map(o=>o.id),['allow','deny','stop']);
assert.equal(approval.answer({decision:{selected:['deny']}}),'deny');
assert.throws(()=>approval.answer({decision:{selected:['allow-session']}}));
assert.throws(()=>approval.answer({decision:{selected:['allow'],text:'yes'}}));
assert.equal(guardRequest({...opened,context:{toolName:'bash',input:{command:'different'}}},'/isolated'),undefined);
assert.equal(guardRequest({...opened,feature:'pathAccess'},'/isolated'),undefined);
assert(!matchesFactory(approval,()=>{}));
console.log('Pi custom contracts: exact answer shapes, amended text, complete approval scope, unsupported/ambiguous data rejected');

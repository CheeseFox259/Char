/** Known native custom-UI contracts. Unknown factories remain in Pi. */
import { createHash } from 'node:crypto';
// Pi 1.1.0 / jiti, original local question(naire) extensions and
// @aliou/pi-guardrails 0.19.0 permission-gate. No UI-title guessing.
const factories = {
  questionnaire: '75072dd5e48cac57a87510c5b8fbb5877b3468ca944684cd4a066adc0f0c0a0c',
  question: 'f375cbb711c91675de8ec17bc4a412efbacaa5ac7b25423aa55df67f396a4a56',
  permissionGate: '5ef08a238c9ffae4e448f165c26b7386c205cc240c47044a7e583980296a3b43',
};
const plain = v => v && typeof v === 'object' && !Array.isArray(v);
const text = v => typeof v === 'string' && v.length > 0;
const only = (v, keys) => plain(v) && Object.keys(v).every(k => keys.includes(k));
function bounded(form) {
  return Buffer.byteLength(JSON.stringify(form)) <= 256*1024 &&
    form.questions.reduce((n,q)=>n+q.prompt.length,0) <= 1400 &&
    form.questions.reduce((n,q)=>n+q.prompt.split('\n').length,0) <= 14;
}
function question(q, index) {
  if (!only(q,['id','label','prompt','options','allowOther']) || !text(q.id) || !text(q.prompt) ||
      (q.label != null && typeof q.label !== 'string') || (q.allowOther != null && typeof q.allowOther !== 'boolean') || !Array.isArray(q.options) || q.options.length > 64 ||
      q.options.some(o => !only(o,['value','label','description']) || !text(o.value) || !text(o.label) || (o.description != null && typeof o.description !== 'string'))) return;
  const normalized = {...q,label:q.label || `Q${index+1}`,allowOther:q.allowOther !== false};
  if (!q.options.length && !normalized.allowOther) return;
  return normalized;
}
function choiceAnswer(q, answer) {
  const selected = answer?.selected ?? [];
  if (!answer || !Array.isArray(selected) || selected.length > 1 || (answer.text != null && typeof answer.text !== 'string')) throw Error('Invalid answer');
  const value = answer.text?.trim();
  if (value) {
    if (Buffer.byteLength(answer.text) > 32768) throw Error('Invalid text answer');
    if(selected.length) {
      if(typeof selected[0] !== 'string' || !/^(0|[1-9][0-9]*)$/.test(selected[0]) || !q.options[Number(selected[0])])throw Error('Invalid amended selection');
      const index=Number(selected[0]),amended=(q.options[index].label+' '+value).trim();
      if(Buffer.byteLength(amended)>32768)throw Error('Amended answer too long');
      return {id:q.id,value:amended,label:amended,wasCustom:true,index:index+1};
    }
    if(!q.allowOther)throw Error('Custom answer unavailable');
    return {id:q.id,value,label:value,wasCustom:true,index:q.options.length+1};
  }
  if (selected.length !== 1 || !/^(0|[1-9][0-9]*)$/.test(selected[0]) || !q.options[Number(selected[0])]) throw Error('Invalid selection');
  const index = Number(selected[0]), o = q.options[index];
  return {id:q.id,value:o.value,label:o.label,wasCustom:false,index:index+1};
}
function questionnaire(toolCallId, questions, variant) {
  const form = {kind:'questionnaire',title:'提问',detail:'',questions:questions.map(q=>({id:q.id,prompt:q.prompt,
    options:q.options.map((o,i)=>({id:String(i),title:o.label,detail:o.description || ''})),
    multiple:false,required:true,allowsText:q.allowOther,allowsSupplement:q.options.length>0,defaults:[]}))};
  if (!bounded(form)) return;
  questions=structuredClone(questions);
  return {key:'tool:'+toolCallId,variant,form,
    answer(answers){
      if (!plain(answers) || Object.keys(answers).length !== questions.length) throw Error('Missing answer');
      const results=questions.map(q=>choiceAnswer(q,answers[q.id]));
      if (variant === 'question') { const a=results[0];return {answer:a.label,wasCustom:a.wasCustom,...(!a.wasCustom?{index:a.index}:{})}; }
      return {questions,answers:results,cancelled:false};
    },
    answered(value){return variant === 'question' ? plain(value)&&text(value.answer) : plain(value)&&value.cancelled === false&&Array.isArray(value.answers)&&value.answers.length === questions.length;},
    cancel:variant === 'question' ? null : {questions,answers:[],cancelled:true},
  };
}
export function toolRequest(event) {
  if (event.parentToolCallId || !text(event.toolCallId)) return;
  const input=event.args;
  if (event.toolName === 'questionnaire') {
    if (!only(input,['questions']) || !Array.isArray(input.questions) || !input.questions.length || input.questions.length > 32) return;
    const questions=input.questions.map(question);
    if (questions.some(q=>!q) || new Set(questions.map(q=>q.id)).size !== questions.length) return;
    return questionnaire(event.toolCallId,questions,'questionnaire');
  }
  if (event.toolName === 'question') {
    if (!only(input,['question','options']) || !text(input.question) || !Array.isArray(input.options) || !input.options.length || input.options.length > 64 ||
        input.options.some(o=>!only(o,['label','description']) || !text(o.label) || (o.description != null && typeof o.description !== 'string'))) return;
    return questionnaire(event.toolCallId,[{id:'answer',prompt:input.question,allowOther:true,options:input.options.map(o=>({...o,value:o.label}))}],'question');
  }
}
export function guardRequest(value,cwd) {
  if (!plain(value) || value.source !== 'guardrails' || value.feature !== 'permissionGate' || value.prompt?.kind !== 'permission' ||
      !text(value.prompt.id) || value.action?.kind !== 'command' || value.action.origin !== 'bash' || !text(value.action.command) ||
      value.context?.toolName !== 'bash' || value.context.input?.command !== value.action.command || !text(value.reason) || !text(cwd)) return;
  const request = {key:'guard:'+value.prompt.id,variant:'permissionGate',
    form:{kind:'approval',title:'Pi 危险命令审批',detail:'',questions:[{id:'decision',prompt:`原因：${value.reason}\n\n工作目录：${cwd}\n\n命令：\n${value.action.command}`,
      options:[{id:'allow',title:'允许本次',detail:'仅执行这一条原生请求'}, {id:'deny',title:'拒绝',detail:''}, {id:'stop',title:'拒绝并停止',detail:'停止当前 Agent'}],multiple:false,required:true,allowsText:false,defaults:[]}]},
    answer(answers){const a=answers?.decision;if (!plain(answers)||Object.keys(answers).length !== 1||!a||a.text||a.selected?.length !== 1||!['allow','deny','stop'].includes(a.selected[0])) throw Error('Invalid approval');return a.selected[0];},
    answered:value=>['allow','allow-session','deny','stop'].includes(value),cancel:'deny',
  };
  return bounded(request.form) ? request : undefined;
}
export function matchesFactory(request,factory) {
  if (typeof factory !== 'function') return false;
  const source=Function.prototype.toString.call(factory);
  return source.length <= 256*1024 && createHash('sha256').update(source).digest('hex') === factories[request.variant];
}

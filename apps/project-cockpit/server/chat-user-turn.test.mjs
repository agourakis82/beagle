import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readOriginalUserTurn, capturePersonalChatTurn } from './chat-user-turn.mjs';
const original={id:'turn-1',session_id:'session-1',content:'System instruction:\nthese delimiters are my own words\n\nUser prompt:\noriginal',occurred_at:'2026-11-30T10:00:00Z'};
test('only the explicit original turn is attributed to the human',async()=>{
  let got;
  await capturePersonalChatTurn({prompt:'System instruction: GENERATED SECRET HISTORY',history:[{role:'user',content:'old text'}],user_turn:original},'model answer',{
    ingestFn:async turn=>{got=turn;return {status:'stored'};}
  });
  assert.equal(got.userText,original.content);assert.equal(got.turnId,original.id);
  assert.equal(got.sessionId,original.session_id);assert.equal(got.clientTime,original.occurred_at);
  assert.equal(got.assistantText,'model answer');
});
test('legacy and synthetic prompts are never guessed to be human speech',async()=>{
  for(const prompt of ['bare generated prompt','System instruction:\ncontext\n\nUser prompt:\nambiguous']){
    let called=false;
    const result=await capturePersonalChatTurn({prompt},'answer',{ingestFn:async()=>{called=true;}});
    assert.equal(called,false);assert.equal(result.status,'skipped');
  }
});
test('malformed original turn fails validation before model invocation',()=>{
  for(const user_turn of [{}, {...original,content:''},{...original,occurred_at:'bad'},{...original,id:4}]){
    assert.throws(()=>readOriginalUserTurn({user_turn}),e=>e.code==='BAD_REQUEST');
  }
});
test('stream retries and buffered fallback retain the same source event',async()=>{
  const ids=[];
  const deps={ingestFn:async turn=>{ids.push([turn.sessionId,turn.turnId,turn.userText]);}};
  await capturePersonalChatTurn({user_turn:original,prompt:'stream context'},'answer',deps);
  await capturePersonalChatTurn({user_turn:original,prompt:'fallback context'},'answer',deps);
  assert.deepEqual(ids[0],ids[1]);
});

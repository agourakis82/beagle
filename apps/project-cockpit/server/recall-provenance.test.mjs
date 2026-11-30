import { test } from 'node:test';
import assert from 'node:assert/strict';
import { memoryProvenanceLabel, stampMemories } from './temporal-context.mjs';
import { fetchExocortexContext } from './auth-bridge.mjs';

test('model-first content keeps original authorship after human claim', () => {
  assert.equal(memoryProvenanceLabel({original_actor:'model_generated',trust_tier:'claimed',
    provenance_observations:[{actor:'user_stated',trust_tier:'claimed'}]}),
    'texto gerado por modelo; também registrado em fala do usuário; autoria original preservada');
});
test('trust alone never invents human authorship', () => {
  assert.equal(memoryProvenanceLabel({trust_tier:'corroborated'}),'autoria não registrada');
  assert.equal(memoryProvenanceLabel({original_actor:'model_distilled'}),'resumo derivado por modelo');
});
test('dated human and undated derived records retain distinct provenance', () => {
  const rows=stampMemories([
    {text:'original',original_actor:'user_stated',occurred_at:'2026-11-29T12:00:00Z'},
    {text:'derived',original_actor:'model_distilled',occurred_at:'invalid',created_at:'2026-11-30T12:00:00Z'},
  ],new Date('2026-11-30T12:00:00Z'));
  assert.match(rows[0],/\[ontem\] \[fala do usuário\]/);
  assert.equal(rows[1],'[data não registrada] [resumo derivado por modelo] derived');
});
test('broad recall retains date and provenance from query response', async () => {
  const result=await fetchExocortexContext('synthetic', {personal:true,fetchImpl:async()=>({ok:true,json:async()=>({results:[
    {text:'synthetic summary',original_actor:'model_distilled',occurred_at:'2026-11-30T12:00:00Z'},
    {text:'legacy',occurred_at:null},
  ]})})});
  assert.match(result,/\[2026-11-30T12:00:00.000Z\] \[resumo derivado por modelo\] synthetic summary/);
  assert.match(result,/\[data não registrada\] \[autoria não registrada\] legacy/);
});

test('external and system actors remain distinct from human speech', () => {
  assert.equal(memoryProvenanceLabel({original_actor:'external_import'}),'fonte externa');
  assert.equal(memoryProvenanceLabel({original_actor:'system'}),'registro de sistema');
});

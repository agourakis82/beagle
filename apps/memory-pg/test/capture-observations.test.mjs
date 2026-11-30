import {test,before,beforeEach,after} from 'node:test';
import assert from 'node:assert/strict';
import {makePool,ensureSchema} from '../src/db.mjs';
import {captureRecord} from '../src/capture.mjs';
import {retrieve} from '../src/retrieve.mjs';
import {recentTrusted} from '../src/recent.mjs';
import {promoteRecords} from '../src/promote.mjs';
const dsn=process.env.MEMORY_PG_TEST_DSN;
if(!dsn||!/\/[^/]*test[^/]*$/i.test(dsn))throw new Error('Dedicated scratch test database required');
const pool=makePool(dsn);
before(async()=>{await ensureSchema(pool);await ensureSchema(pool);});
beforeEach(async()=>{await pool.query('TRUNCATE records CASCADE');});
after(async()=>{await pool.end();});
const content='Synthetic provenance observations quartz';
const input=(actor,turn='t1')=>({source_type:'ConversationPassage',content,prov_actor:actor,prov_surface:'synthetic-test',occurred_at:new Date().toISOString(),metadata:{session_id:'s1',turn_id:turn,role:actor==='user_stated'?'user':'assistant'}});
const observations=async()=> (await pool.query('SELECT * FROM capture_observations ORDER BY created_at,id')).rows;
test('model-first content retains both authors with separate immutable receipts',async()=>{
  const model=await captureRecord(pool,input('model_generated'));
  const user=await captureRecord(pool,input('user_stated'));
  assert.equal(model.id,user.id);assert.notEqual(model.observation_id,user.observation_id);
  assert.equal(user.created,false);
  const original=(await pool.query('SELECT prov_actor,trust_tier,metadata FROM records WHERE id=$1',[model.id])).rows[0];
  assert.equal(original.prov_actor,'model_generated');assert.equal(original.trust_tier,'unverified');assert.equal(original.metadata.role,'assistant');
  assert.deepEqual(new Set((await observations()).map(x=>x.prov_actor)),new Set(['model_generated','user_stated']));
  const recent=await recentTrusted(pool);assert.equal(recent.length,1);assert.equal(recent[0].trust_tier,'claimed');
  assert.equal(recent[0].original_actor,'model_generated');assert.equal(recent[0].provenance_observations.length,2);
  await promoteRecords(pool);assert.equal((await recentTrusted(pool)).length,1,'scheduled promotion cannot hide the new assertion');
});
test('concurrent retries deduplicate content and event; another turn remains distinct',async()=>{
  const rec=input('user_stated');
  const results=await Promise.all(Array.from({length:12},()=>captureRecord(pool,rec)));
  assert.equal(new Set(results.map(x=>x.id)).size,1);assert.equal(new Set(results.map(x=>x.observation_id)).size,1);
  assert.equal(results.filter(x=>x.created).length,1);assert.equal((await observations()).length,1);
  const second=await captureRecord(pool,input('user_stated','t2'));
  assert.equal(second.id,results[0].id);assert.notEqual(second.observation_id,results[0].observation_id);
  assert.equal((await observations()).length,2);
  assert.equal(Number((await pool.query('SELECT count(*) FROM pending_embeddings')).rows[0].count),1);
});
test('model-only observations cannot enter trusted recall',async()=>{
  await captureRecord(pool,input('model_generated'));
  await captureRecord(pool,input('system'));
  assert.equal((await recentTrusted(pool)).length,0);
});
test('a current assertion of old content is recent without rewriting the old event',async()=>{
  const old=input('model_generated');old.occurred_at='2000-01-01T00:00:00Z';
  const first=await captureRecord(pool,old);await captureRecord(pool,input('user_stated'));
  const recent=await recentTrusted(pool);assert.equal(recent.length,1);assert.ok(new Date(recent[0].occurred_at).getFullYear()>2000);
  assert.equal(new Date((await pool.query('SELECT occurred_at FROM records WHERE id=$1',[first.id])).rows[0].occurred_at).getFullYear(),2000);
});
test('trusted hybrid recall includes an exact human assertion with its evidence',async()=>{
  const model=await captureRecord(pool,input('model_generated'));await captureRecord(pool,input('user_stated'));
  const vector=new Array(1024).fill(0);vector[0]=1;
  await pool.query("INSERT INTO embeddings(chunk_id,embedding,model_version) SELECT id,$2::halfvec,'test' FROM chunks WHERE record_id=$1",[model.id,JSON.stringify(vector)]);
  const hits=await retrieve(pool,{queryText:'quartz',queryEmbedding:vector,trustedOnly:true,k:5});
  assert.equal(hits.length,1);assert.equal(hits[0].trust_tier,'claimed');assert.equal(hits[0].original_actor,'model_generated');
  assert.ok(hits[0].provenance_observations.some(x=>x.actor==='user_stated'));
});
test('distillation can cite a user observation without relabeling its content record',async()=>{
  const model=await captureRecord(pool,input('model_generated'));await captureRecord(pool,input('user_stated'));
  const derived=await captureRecord(pool,{...input('model_distilled'),content:'Synthetic derivative',prov_derived_from:[model.id]});
  const row=(await pool.query('SELECT prov_orphan,trust_tier FROM records WHERE id=$1',[derived.id])).rows[0];
  assert.equal(row.prov_orphan,false);assert.equal(row.trust_tier,'claimed');
});

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { ingestPersonalTurn, handleIngestRequest } from './memory-ingest.mjs';
const turn = { sessionId: 'synthetic-durability', userText: 'synthetic user', assistantText: 'synthetic assistant' };
const deps = {
  tokenFn: async () => null,
  captureFn: async rec => ({ id: rec.prov_actor, created: true }),
  distillFn: async () => [],
};
test('canonical transcript is captured before distillation starts', async () => {
  const events = [];
  await ingestPersonalTurn(turn, { ...deps,
    captureFn: async rec => { events.push(rec.prov_actor); return { id: rec.prov_actor }; },
    distillFn: async () => { events.push('distill'); return []; },
  });
  assert.deepEqual(events, ['user_stated', 'model_generated', 'distill']);
});
test('capture failure cannot receive a successful offline acknowledgement', async () => {
  const result = await handleIngestRequest(turn, {
    ingestFn: input => ingestPersonalTurn(input, { ...deps, captureFn: async () => null }),
  });
  assert.equal(result.status, 503);
});
test('partial capture does not acknowledge the whole exchange', async () => {
  const result = await handleIngestRequest(turn, {
    ingestFn: input => ingestPersonalTurn(input, { ...deps,
      captureFn: async rec => rec.prov_actor === 'user_stated' ? { id: 'user' } : null,
    }),
  });
  assert.equal(result.status, 503);
});
test('successful capture returns record ids after persistence', async () => {
  const result = await handleIngestRequest(turn, {
    ingestFn: input => ingestPersonalTurn(input, deps),
  });
  assert.equal(result.status, 200);
  assert.equal(result.body.status, 'stored');
  assert.deepEqual(result.body.record_ids, ['user_stated', 'model_generated']);
});
test('thrown ingestion failures become retryable HTTP failures', async () => {
  const result = await handleIngestRequest(turn, { ingestFn: async () => { throw new Error('unavailable'); } });
  assert.equal(result.status, 503);
});
test('failed enrichment cannot erase successful canonical capture', async () => {
  const result = await ingestPersonalTurn(turn, { ...deps, distillFn: async () => { throw new Error('router down'); } });
  assert.equal(result?.status, 'stored');
  assert.deepEqual(result.record_ids, ['user_stated', 'model_generated']);
});
test('offline acknowledgement waits for capture but not optional enrichment', async () => {
  let releaseCapture, releaseDistill;
  const captureGate = new Promise(resolve => { releaseCapture = resolve; });
  const distillGate = new Promise(resolve => { releaseDistill = resolve; });
  let acknowledged = false;
  const request = handleIngestRequest(turn, {
    ingestFn: (input, options) => ingestPersonalTurn(input, { ...deps, ...options,
      captureFn: async rec => { await captureGate; return { id: rec.prov_actor }; },
      distillFn: () => distillGate,
    }),
  }).then(result => { acknowledged = true; return result; });
  await new Promise(resolve => setImmediate(resolve));
  assert.equal(acknowledged, false);
  releaseCapture();
  await new Promise(resolve => setImmediate(resolve));
  try {
    assert.equal(acknowledged, true, 'distillation must not hold the ack');
    assert.equal((await request).status, 200);
  } finally { releaseDistill([]); }
});
test('retry after partial persistence completes without losing the first record', async () => {
  const rows = new Map();
  let failAssistant = true;
  const ingestFn = (input, options) => ingestPersonalTurn(input, { ...deps, ...options,
    captureFn: async rec => {
      if (failAssistant && rec.prov_actor === 'model_generated') return null;
      const created = !rows.has(rec.content);
      if (created) rows.set(rec.content, rec.prov_actor);
      return { id: rows.get(rec.content), created };
    },
  });
  assert.equal((await handleIngestRequest(turn, { ingestFn })).status, 503);
  assert.equal(rows.size, 1);
  failAssistant = false;
  assert.equal((await handleIngestRequest(turn, { ingestFn })).status, 200);
  assert.equal(rows.size, 2);
});

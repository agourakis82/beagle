import { test } from 'node:test';
import assert from 'node:assert/strict';
import { registerMobileRoutes } from './mobile-routes.mjs';
function route(ingestPersonalTurn) {
  let handler;
  const app = new Proxy({}, { get: (_, method) => (path, ...handlers) => {
    if (method === 'post' && path === '/api/mobile/v1/ingest') handler = handlers.at(-1);
  } });
  registerMobileRoutes(app, { ingestPersonalTurn });
  return async body => {
    const response = { code: 200, body: null,
      status(code) { this.code = code; return this; },
      json(value) { this.body = value; return this; },
    };
    await handler({ body }, response);
    return response;
  };
}
test('mobile route propagates retryable persistence errors through envelope', async () => {
  const res = await route(async () => ({ status: 'failed' }))({ userText: 'synthetic' });
  assert.equal(res.code, 503);
  assert.equal(res.body.ok, false);
  assert.equal(res.body.data, null);
  assert.equal(res.body.error.retryable, true);
});
test('mobile route propagates invalid input as HTTP 400', async () => {
  const res = await route(async () => { throw new Error('must not call'); })({});
  assert.equal(res.code, 400);
  assert.equal(res.body.ok, false);
});
test('mobile route returns stored only with confirmed canonical ids', async () => {
  const res = await route(async () => ({ status: 'stored', record_ids: ['synthetic-id'] }))({ userText: 'synthetic' });
  assert.equal(res.code, 200);
  assert.equal(res.body.ok, true);
  assert.equal(res.body.data.status, 'stored');
});

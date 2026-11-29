import { test } from "node:test";
import assert from "node:assert/strict";
import { registerMobileRoutes } from "./mobile-routes.mjs";

test("GET /api/mobile/v1/space-weather returns { ok: true, latest } from injected fetcher", async () => {
  const routes = new Map();
  const fakeApp = {
    get: (path, ...handlers) => routes.set(`GET ${path}`, handlers.at(-1)),
    post: (path, ...handlers) => routes.set(`POST ${path}`, handlers.at(-1)),
    delete: (path, ...handlers) => routes.set(`DELETE ${path}`, handlers.at(-1)),
  };

  const sample = { kp: 5.3, dst: -68, solarWind: 410, bz: -4.2, ts: "2026-06-29T09:00:00Z" };
  registerMobileRoutes(fakeApp, {
    fetchSpaceWeatherNow: async () => sample,
  });

  const handler = routes.get("GET /api/mobile/v1/space-weather");
  assert.equal(typeof handler, "function", "space-weather route registered");

  let payload = null;
  const fakeRes = {
    json(obj) {
      payload = obj;
    },
  };
  await handler({}, fakeRes);
  assert.deepEqual(payload, { ok: true, latest: sample });
});

test("GET /api/mobile/v1/space-weather degrades gracefully to { ok: true, latest: null }", async () => {
  const routes = new Map();
  const fakeApp = {
    get: (path, ...handlers) => routes.set(`GET ${path}`, handlers.at(-1)),
    post: () => {},
    delete: () => {},
  };

  registerMobileRoutes(fakeApp, {
    fetchSpaceWeatherNow: async () => null,
  });

  let payload = null;
  await routes.get("GET /api/mobile/v1/space-weather")(
    {},
    { json(obj) { payload = obj; } }
  );
  assert.deepEqual(payload, { ok: true, latest: null });
});

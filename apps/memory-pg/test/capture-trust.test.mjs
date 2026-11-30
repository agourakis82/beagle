import { test, before, beforeEach, after } from "node:test";
import assert from "node:assert/strict";
import { makePool, ensureSchema } from "../src/db.mjs";
import { captureRecord } from "../src/capture.mjs";
import { promoteRecords } from "../src/promote.mjs";

const dsn = process.env.MEMORY_PG_TEST_DSN;
if (!dsn || !/\/[^/]*test[^/]*$/i.test(dsn)) {
  throw new Error("MEMORY_PG_TEST_DSN must name a dedicated scratch test database");
}
const pool = makePool(dsn);
before(async () => { await ensureSchema(pool); });
beforeEach(async () => { await pool.query("TRUNCATE records CASCADE"); });
after(async () => { await pool.end(); });
const row = async id => (await pool.query(
  "SELECT trust_tier, prov_actor, prov_orphan FROM records WHERE id=$1", [id])).rows[0];

for (const [actor, tier] of [
  ["user_stated", "claimed"], ["external_import", "claimed"],
  ["model_generated", "unverified"], ["system", "unverified"],
]) {
  test(`${actor} has ${tier} immediately and after promotion`, async () => {
    const r = await captureRecord(pool, { source_type: "test", content: `Synthetic ${actor}`, prov_actor: actor });
    assert.equal((await row(r.id)).trust_tier, tier);
    await promoteRecords(pool);
    assert.equal((await row(r.id)).trust_tier, tier);
  });
}

test("distilled content needs an eligible ancestor before receiving claimed", async () => {
  const user = await captureRecord(pool, { source_type: "test", content: "Synthetic user", prov_actor: "user_stated" });
  const model = await captureRecord(pool, { source_type: "test", content: "Synthetic model" });
  for (const [name, refs, tier] of [
    ["none", [], "unverified"], ["model", [model.id], "unverified"], ["user", [user.id], "claimed"],
  ]) {
    const r = await captureRecord(pool, { source_type: "test", content: `Synthetic derivation ${name}`,
      prov_actor: "model_distilled", prov_derived_from: refs });
    const initial = await row(r.id);
    assert.equal(initial.trust_tier, tier);
    assert.equal(initial.prov_orphan, tier === "unverified");
    await promoteRecords(pool);
    assert.deepEqual(await row(r.id), initial);
  }
});

test("duplicate capture cannot upgrade model text by relabeling its actor", async () => {
  const content = "Synthetic duplicate: model authored this first";
  const original = await captureRecord(pool, { source_type: "test", content });
  const replay = await captureRecord(pool, { source_type: "test", content, prov_actor: "user_stated" });
  assert.equal(replay.created, false);
  assert.equal(replay.id, original.id);
  assert.deepEqual(await row(original.id), { trust_tier: "unverified", prov_actor: "model_generated", prov_orphan: false });
});

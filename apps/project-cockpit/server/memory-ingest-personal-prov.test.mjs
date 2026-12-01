import { test } from "node:test";
import assert from "node:assert/strict";
import { ingestPersonalTurn, normalizeUserTurn } from "./memory-ingest.mjs";

test("ingestPersonalTurn writes provenance: user_stated, model_generated, model_distilled+derived_from", async () => {
  const captures = [];
  const deps = {
    fetchImpl: async () => ({ ok: true, json: async () => ({}) }),
    tokenFn: async () => "tok",
    memoryPgUrl: "http://memory-pg",
    distillFn: async () => ["Demetrios runs marathons."],
    captureFn: async (rec) => {
      captures.push(rec);
      if (rec.prov_actor === "user_stated") return { id: "user-rec-1", created: true };
      return { id: `rec-${captures.length}`, created: true };
    },
  };
  await ingestPersonalTurn(
    { sessionId: "home:companion", userText: "I run marathons", assistantText: "Nice!", clientTime: null, timezone: null },
    deps,
  );

  const byActor = (a) => captures.filter((c) => c.prov_actor === a);
  assert.equal(byActor("user_stated").length, 1);
  assert.equal(byActor("user_stated")[0].content, "I run marathons");
  assert.equal(byActor("model_generated").length, 1);
  const atoms = byActor("model_distilled");
  assert.equal(atoms.length, 1);
  assert.equal(atoms[0].content, "Demetrios runs marathons.");
  assert.deepEqual(atoms[0].prov_derived_from, ["user-rec-1"]);
});

test("ingestPersonalTurn is fail-soft: a capture error never throws", async () => {
  await ingestPersonalTurn(
    { sessionId: "s", userText: "hi", assistantText: "ok" },
    {
      fetchImpl: async () => ({ ok: true, json: async () => ({}) }),
      tokenFn: async () => "t",
      memoryPgUrl: "http://memory-pg",
      distillFn: async () => [],
      captureFn: async () => { throw new Error("capture down"); },
    },
  );
  assert.ok(true);
});

test("ingestPersonalTurn prefers user_turn envelope over contextual prompt and preserves id + occurred_at + session_id", async () => {
  const captures = [];
  const verbatimBodies = [];
  const deps = {
    fetchImpl: async (_url, init) => {
      verbatimBodies.push(JSON.parse(init.body));
      return { ok: true, json: async () => ({}) };
    },
    tokenFn: async () => ({ token: "tok" }),
    memoryPgUrl: "http://memory-pg",
    distillFn: async ({ userText }) => [`distilled:${userText}`],
    captureFn: async (rec) => {
      captures.push(rec);
      return { id: rec.prov_actor === "user_stated" ? "u-1" : "x-1", created: true };
    },
  };

  await ingestPersonalTurn(
    {
      sessionId: "",
      userText: "[PDF anexado: paper.pdf · 8 páginas]\nscraped pdf text\n\nminha fala limpa",
      userTurn: normalizeUserTurn({
        id: "turn-uuid-42",
        session_id: "conv:real-thread",
        content: "minha fala limpa",
        occurred_at: "2026-12-01T12:00:00Z",
      }),
      assistantText: "Entendi o teu ponto.",
      clientTime: "2026-12-01T12:00:05Z",
      timezone: "America/Sao_Paulo",
    },
    deps,
  );

  const userRec = captures.find((c) => c.prov_actor === "user_stated");
  assert.ok(userRec);
  assert.equal(userRec.content, "minha fala limpa");
  assert.equal(userRec.occurred_at, "2026-12-01T12:00:00Z");
  assert.equal(userRec.metadata.session_id, "conv:real-thread");
  assert.equal(userRec.metadata.client_turn_id, "turn-uuid-42");

  const atomRec = captures.find((c) => c.prov_actor === "model_distilled");
  assert.equal(atomRec.content, "distilled:minha fala limpa");
  assert.equal(verbatimBodies[0].session_id, "conv:real-thread");
  assert.equal(verbatimBodies[0].turns[0].content, "minha fala limpa");
  assert.equal(verbatimBodies[0].metadata.client_turn_id, "turn-uuid-42");
});

test("ingestPersonalTurn skips attachment-only turn when user_turn envelope has empty content", async () => {
  const captures = [];
  await ingestPersonalTurn(
    {
      sessionId: "conv:doc-only",
      userText: "[PDF anexado: bula.pdf · 12 páginas]\nuntrusted document text",
      userTurn: normalizeUserTurn({
        id: "turn-empty",
        session_id: "conv:doc-only",
        content: "   ",
        occurred_at: "2026-12-01T12:00:00Z",
      }),
      assistantText: "Resumo do PDF.",
    },
    {
      fetchImpl: async () => ({ ok: true, json: async () => ({}) }),
      tokenFn: async () => ({ token: "tok" }),
      memoryPgUrl: "http://memory-pg",
      distillFn: async () => ["should not run"],
      captureFn: async (rec) => { captures.push(rec); return { id: "1", created: true }; },
    },
  );
  assert.equal(captures.length, 0);
});

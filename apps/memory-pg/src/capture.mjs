// capture.mjs — Phase 1, Task 1.2: transactional outbox capture.
//
// `captureRecord` writes a record + its chunks + a pending_embeddings queue row
// in ONE transaction. This is the ACID core that replaces the corruption-prone
// JSONL append: concurrent captures can never produce partial/interleaved rows,
// Content is deduplicated on content_sha256; source events have separate receipts.

import crypto from "node:crypto";
import { chunkText } from "./chunk.mjs";

function sha256hex(s) {
  return crypto.createHash("sha256").update(s).digest("hex");
}

// Phase 4 graph extraction is opt-in: only enqueue pending_graph when explicitly
// enabled, so the sovereign-LLM-per-record cost never starts by accident.
function graphEnabled() {
  const v = (process.env.MEMORY_PG_GRAPH_ENABLED || "").trim();
  return v === "1" || v.toLowerCase() === "true" || v.toLowerCase() === "on";
}

// Postgres text and jsonb both reject embedded NUL (0x00) bytes
// ("invalid byte sequence for encoding UTF8: 0x00"). The live exocortex corpus
// contains them, so the ACID capture path strips NUL from content and from every
// string in the metadata before persisting — one bad byte must never abort a
// capture (or a migration batch).
function stripNul(s) {
  return s.indexOf("\u0000") === -1 ? s : s.replace(/\u0000/g, "");
}

function deepStripNul(v) {
  if (typeof v === "string") return stripNul(v);
  if (Array.isArray(v)) return v.map(deepStripNul);
  if (v && typeof v === "object") {
    const out = {};
    for (const [k, val] of Object.entries(v)) out[stripNul(k)] = deepStripNul(val);
    return out;
  }
  return v;
}

/**
 * The idempotency / dedup key for a record: sha256 of the NUL-stripped content,
 * exactly as captureRecord stores it. Exported so the dual-write reconciliation
 * can recompute it without drifting from the capture path.
 * @param {string} content
 * @returns {string} hex sha256
 */
export function contentSha256(content) {
  return sha256hex(stripNul(content));
}

/**
 * Capture a record transactionally.
 *
 * @param {import("pg").Pool} pool
 * @param {{
 *   source_type: string,
 *   content: string,
 *   metadata?: object,
 *   occurred_at?: string|Date|null,
 *   privacy_class?: string,
 *   decay_class?: string,
 * }} rec
 * @returns {Promise<{id: string, observation_id: string, created: boolean, chunk_count: number}>}
 */
// A retry of the same source event returns its receipt. A different speaker,
// surface, session, turn or derivation is a different observation of the content.
async function captureObservation(client, id, rec) {
  const metadata = rec.metadata;
  const time = rec.occurred_at == null ? null : new Date(rec.occurred_at).toISOString();
  const key = sha256hex(JSON.stringify([
    id, rec.source_type, rec.prov_actor, rec.prov_surface,
    metadata.session_id ?? null, metadata.role ?? null,
    metadata.turn_id || time, [...rec.prov_derived_from].sort(),
  ]));
  const params = [id, key, rec.source_type, rec.prov_actor, rec.prov_surface,
    rec.prov_derived_from, rec.prov_confidence, rec.prov_orphan, time, JSON.stringify(metadata)];
  const result = await client.query(`INSERT INTO capture_observations
    (record_id, observation_sha256, source_type, prov_actor, prov_surface,
     prov_derived_from, prov_confidence, prov_orphan, occurred_at, metadata, trust_tier)
    VALUES ($1,$2,$3,$4,$5,$6::uuid[],$7,$8,$9,$10::jsonb,
      CASE WHEN NOT $8 AND $4 IN ('user_stated','external_import','model_distilled')
        THEN 'claimed' ELSE 'unverified' END)
    ON CONFLICT (observation_sha256) DO NOTHING RETURNING id`, params);
  if (result.rowCount) return result.rows[0].id;
  return (await client.query('SELECT id FROM capture_observations WHERE observation_sha256=$1', [key])).rows[0].id;
}

export async function captureRecord(pool, rec) {
  const {
    source_type,
    content,
    metadata = {},
    occurred_at = null,
    privacy_class = "sensitive",
    decay_class = "identity",
    prov_actor = "model_generated",
    prov_surface = null,
    prov_derived_from = [],
    prov_confidence = null,
    prov_asserted_at = null,
  } = rec;

  const VALID_ACTORS = new Set([
    "user_stated", "model_generated", "model_distilled", "external_import", "system",
  ]);
  if (!VALID_ACTORS.has(prov_actor)) {
    throw new Error(`captureRecord: invalid prov_actor ${prov_actor}`);
  }

  if (!source_type) throw new Error("captureRecord: source_type is required");
  if (typeof content !== "string" || content.length === 0) {
    throw new Error("captureRecord: content must be a non-empty string");
  }

  // Strip NUL bytes (Postgres-incompatible) before hashing so idempotency keys
  // the stored content, and sanitize metadata strings the same way.
  const safeContent = stripNul(content);
  const safeMetadata = deepStripNul(metadata);
  const content_sha256 = contentSha256(content);

  const client = await pool.connect();
  try {
    await client.query("BEGIN");

    // Orphan check (design spec §1): a distilled record with no user_stated /
    // external_import ancestor cannot be trusted as biography. Computed inside the
    // txn so the flag is consistent with the ancestors that exist at write time.
    let prov_orphan = false;
    if (prov_actor === "model_distilled") {
      if (!Array.isArray(prov_derived_from) || prov_derived_from.length === 0) {
        prov_orphan = true;
      } else {
        const anc = await client.query(
          `SELECT 1 FROM records
            WHERE id = ANY($1::uuid[])
              AND (prov_actor IN ('user_stated', 'external_import') OR EXISTS (
                SELECT 1 FROM capture_observations o WHERE o.record_id=records.id
                  AND o.prov_actor IN ('user_stated','external_import') AND NOT o.prov_orphan))
            LIMIT 1`,
          [prov_derived_from],
        );
        prov_orphan = anc.rowCount === 0;
      }
    }

    // Assign the same conservative base tier as promoteRecords immediately.
    // Otherwise trustworthy provenance remains invisible to filtered recall until
    // the six-hour promotion job. This never establishes corroboration or truth.
    // On duplicate content_sha256 do nothing: a replay must not upgrade provenance.
    const ins = await client.query(
      `INSERT INTO records
         (source_type, content, metadata, occurred_at, content_sha256, privacy_class, decay_class,
          prov_actor, prov_surface, prov_derived_from, prov_confidence, prov_asserted_at, prov_orphan, trust_tier)
       VALUES ($1, $2, $3::jsonb, $4, $5, $6, $7, $8, $9, $10::uuid[], $11, $12, $13,
         CASE WHEN $13 THEN 'unverified'
              WHEN $8 IN ('user_stated', 'external_import', 'model_distilled') THEN 'claimed'
              ELSE 'unverified' END)
       ON CONFLICT (content_sha256) DO NOTHING
       RETURNING id`,
      [
        source_type, safeContent, JSON.stringify(safeMetadata), occurred_at, content_sha256,
        privacy_class, decay_class, prov_actor, prov_surface, prov_derived_from,
        prov_confidence, prov_asserted_at, prov_orphan,
      ],
    );

    const observation = { source_type, metadata: safeMetadata, occurred_at,
      prov_actor, prov_surface, prov_derived_from, prov_confidence, prov_orphan };
    // Preserve the original row's authorship. A later human assertion gets its
    // own receipt, even if a model captured identical text first.
    if (ins.rowCount === 0) {
      const existing = await client.query(
        "SELECT id FROM records WHERE content_sha256 = $1",
        [content_sha256],
      );
      const id = existing.rows[0].id;
      const observation_id = await captureObservation(client, id, observation);
      await client.query("COMMIT");
      return { id, observation_id, created: false, chunk_count: 0 };
    }

    const id = ins.rows[0].id;
    const observation_id = await captureObservation(client, id, observation);
    const chunks = chunkText(safeContent);

    if (chunks.length > 0) {
      // Bulk insert chunks in a single multi-row statement.
      const values = [];
      const params = [];
      let p = 1;
      for (const ch of chunks) {
        values.push(`($${p++}, $${p++}, $${p++}, $${p++})`);
        params.push(id, ch.chunk_index, ch.text, ch.sha256);
      }
      await client.query(
        `INSERT INTO chunks (record_id, chunk_index, text, content_sha256)
         VALUES ${values.join(", ")}`,
        params,
      );
    }

    // Enqueue exactly one outbox row for the embed worker.
    await client.query(
      "INSERT INTO pending_embeddings (record_id) VALUES ($1)",
      [id],
    );

    // Phase 4 (flag-gated): enqueue graph extraction for the new record. Default
    // OFF — set MEMORY_PG_GRAPH_ENABLED to start populating the knowledge graph
    // going forward (the graph-worker drains pending_graph via the sovereign LLM).
    if (graphEnabled()) {
      await client.query("INSERT INTO pending_graph (record_id) VALUES ($1)", [id]);
    }

    await client.query("COMMIT");
    return { id, observation_id, created: true, chunk_count: chunks.length };
  } catch (err) {
    await client.query("ROLLBACK");
    throw err;
  } finally {
    client.release();
  }
}

export default captureRecord;

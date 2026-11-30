# Capture provenance

`records.content_sha256` deduplicates content. Its original actor, metadata and
occurrence time remain unchanged when another source supplies the same text.
`capture_observations` stores each source event transactionally alongside capture.
The receipt is returned as `observation_id`; `id` remains the content record ID.

Send `metadata.session_id`, `metadata.turn_id` and `metadata.role` when available.
Retries with the same content, actor, surface, source type, session, turn and
ancestry return the same receipt. Without a turn ID, occurrence time is the fallback
event discriminator. Different source events do not require duplicate embeddings.

Recall may return `claimed` when an eligible observation supports previously
unverified content. `original_actor` and `provenance_observations` explain the
attribution. This does not rewrite authorship or establish corroboration of a graph
fact. Results include up to 32 receipts, prioritizing claimed observations; all
receipts remain in the database. Legacy rows are not assigned invented observations.

Apply `sql/007_capture_observations.sql` before deploying the updated query/capture
service. The migration is additive and idempotent; an application rollback can
leave the table in place. Restrict migration lock waits and keep capture/query
authentication enabled. Never infer a human assertion from a generation prompt.

Integration tests require a dedicated `MEMORY_PG_TEST_DSN` database whose name
contains `test`. They truncate their test tables and must never use production.
Run `node --test --test-concurrency=1 test/` against that scratch database.

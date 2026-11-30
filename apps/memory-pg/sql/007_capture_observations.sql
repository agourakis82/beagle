-- Content stays deduplicated; each source assertion has its own immutable receipt.
-- No historical provenance is inferred or rewritten by this migration.
CREATE TABLE IF NOT EXISTS capture_observations (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  record_id uuid NOT NULL REFERENCES records(id) ON DELETE CASCADE,
  observation_sha256 text NOT NULL UNIQUE,
  source_type text NOT NULL,
  prov_actor text NOT NULL CHECK (prov_actor IN
    ('user_stated','model_generated','model_distilled','external_import','system')),
  prov_surface text,
  prov_derived_from uuid[] NOT NULL DEFAULT '{}',
  prov_confidence real,
  prov_orphan boolean NOT NULL DEFAULT false,
  trust_tier text NOT NULL CHECK (trust_tier IN ('claimed','unverified')),
  occurred_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  metadata jsonb NOT NULL DEFAULT '{}'
);
CREATE INDEX IF NOT EXISTS capture_observations_record_idx ON capture_observations(record_id);
CREATE INDEX IF NOT EXISTS capture_observations_claim_idx ON capture_observations(record_id)
  WHERE trust_tier = 'claimed';

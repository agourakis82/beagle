// These SQL fragments accept only internal table aliases, never request input.
// A user assertion makes the content claimed; it does not change its first author
// or establish independent corroboration of a graph fact.
export function effectiveTrustSQL(alias) {
  return `(CASE WHEN COALESCE(${alias}.trust_tier, 'unverified') = 'unverified'
    AND EXISTS (SELECT 1 FROM capture_observations o
      WHERE o.record_id=${alias}.id AND o.trust_tier='claimed')
    THEN 'claimed' ELSE COALESCE(${alias}.trust_tier, 'unverified') END)`;
}
export function observationEvidenceSQL(alias) {
  return `COALESCE((SELECT jsonb_agg(evidence) FROM (
    SELECT o.id AS observation_id, o.prov_actor AS actor, o.prov_surface AS surface,
      o.source_type, o.trust_tier, o.occurred_at,
      o.metadata->>'session_id' AS session_id, o.metadata->>'turn_id' AS turn_id
    FROM capture_observations o WHERE o.record_id=${alias}.id
    ORDER BY (o.trust_tier='claimed') DESC, o.created_at DESC, o.id LIMIT 32
  ) evidence), '[]'::jsonb)`;
}
export function effectiveOccurredSQL(alias) {
  return `COALESCE((SELECT max(o.occurred_at) FROM capture_observations o
    WHERE o.record_id=${alias}.id AND o.trust_tier='claimed'), ${alias}.occurred_at)`;
}

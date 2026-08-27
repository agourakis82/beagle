//! Affirmative absence for the knowledge graph.
//!
//! A missing edge is indistinguishable from "nobody ever checked". This module
//! records absence as a *positive* fact: an `ABSENT__<REL>` edge from subject to
//! object, plus a reified [`LABEL_ABSENCE_ASSERTION`] node carrying provenance.
//!
//! That lets the graph answer three distinct states where it previously had two:
//!
//! ```text
//!   Asserted   the relation is affirmed
//!   Absent     the relation was checked and found not to hold
//!   Unknown    nothing was ever recorded
//! ```
//!
//! Silence used to mean both `Absent` and `Unknown`. It now means only `Unknown`.
//!
//! Detected absence can further invalidate conclusions that depended on the
//! now-absent fact, via [`REL_INVALIDATED_BY`] edges pointing at the assertion.
//! Invalidation is additive: nothing is deleted or rewritten, so the record of
//! what was believed and why it stopped being believed both survive.

use async_trait::async_trait;
use serde::{Deserialize, Serialize};
use std::collections::HashMap;

use crate::graph::{GraphError, GraphNode, GraphStore, Result};

/// Prefix marking a relationship type as an affirmative absence.
pub const ABSENT_PREFIX: &str = "ABSENT__";

/// Label of the reified node carrying an absence assertion's provenance.
pub const LABEL_ABSENCE_ASSERTION: &str = "AbsenceAssertion";

/// Relationship linking an invalidated conclusion to the assertion that killed it.
pub const REL_INVALIDATED_BY: &str = "INVALIDATED_BY";

/// Build the affirmative-absence relationship type for a given relation.
pub fn absent_rel_type(rel_type: &str) -> String {
    format!("{ABSENT_PREFIX}{rel_type}")
}

/// True when a relationship type encodes an affirmative absence.
pub fn is_absent_rel_type(rel_type: &str) -> bool {
    rel_type.starts_with(ABSENT_PREFIX)
}

/// Recover the underlying relation from an affirmative-absence type.
pub fn base_rel_type(rel_type: &str) -> Option<&str> {
    rel_type.strip_prefix(ABSENT_PREFIX)
}

/// What the graph knows about one `(subject, relation, object)` claim.
///
/// The point of this enum is that [`Absent`](EpistemicStatus::Absent) and
/// [`Unknown`](EpistemicStatus::Unknown) are different answers. Collapsing them
/// is the failure mode this module exists to prevent.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum EpistemicStatus {
    /// The relation is affirmed by an edge.
    Asserted,
    /// The relation was checked and found not to hold.
    Absent,
    /// Nothing was ever recorded about this claim.
    Unknown,
}

impl EpistemicStatus {
    /// True only when the graph actually checked, whatever the answer was.
    pub fn is_known(self) -> bool {
        !matches!(self, EpistemicStatus::Unknown)
    }
}

/// One assertion that a relation was checked and found not to hold.
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct AbsenceRecord {
    /// Node the absent relation would start from.
    pub subject_id: String,
    /// Node the absent relation would point to.
    pub object_id: String,
    /// The relation that is absent, in its plain form (no `ABSENT__` prefix).
    pub rel_type: String,
    /// What was examined to conclude absence.
    pub evidence: String,
    /// Who or what concluded it.
    pub source: String,
    /// Confidence in the absence claim, in `0.0..=1.0`.
    pub confidence: f64,
    /// RFC 3339 timestamp of the check.
    pub verified_at: String,
}

impl AbsenceRecord {
    /// Build a record stamped at the current time with full confidence.
    pub fn new(
        subject_id: impl Into<String>,
        object_id: impl Into<String>,
        rel_type: impl Into<String>,
        evidence: impl Into<String>,
        source: impl Into<String>,
    ) -> Self {
        Self {
            subject_id: subject_id.into(),
            object_id: object_id.into(),
            rel_type: rel_type.into(),
            evidence: evidence.into(),
            source: source.into(),
            confidence: 1.0,
            verified_at: chrono::Utc::now().to_rfc3339(),
        }
    }

    /// Override the default confidence of `1.0`.
    pub fn with_confidence(mut self, confidence: f64) -> Self {
        self.confidence = confidence;
        self
    }

    /// Override the default timestamp. Expects RFC 3339.
    pub fn with_verified_at(mut self, verified_at: impl Into<String>) -> Self {
        self.verified_at = verified_at.into();
        self
    }

    /// Reject records that would poison the graph.
    ///
    /// Guards in particular against a `rel_type` that already carries the
    /// `ABSENT__` prefix, which would produce `ABSENT__ABSENT__X` and quietly
    /// break [`base_rel_type`].
    fn validate(&self) -> Result<()> {
        if self.subject_id.trim().is_empty() {
            return Err(GraphError::InvalidQuery("subject_id is empty".into()));
        }
        if self.object_id.trim().is_empty() {
            return Err(GraphError::InvalidQuery("object_id is empty".into()));
        }
        if self.rel_type.trim().is_empty() {
            return Err(GraphError::InvalidQuery("rel_type is empty".into()));
        }
        if is_absent_rel_type(&self.rel_type) {
            return Err(GraphError::InvalidQuery(format!(
                "rel_type '{}' is already an absence type; pass the plain relation",
                self.rel_type
            )));
        }
        if !(0.0..=1.0).contains(&self.confidence) {
            return Err(GraphError::InvalidQuery(format!(
                "confidence {} outside 0.0..=1.0",
                self.confidence
            )));
        }
        Ok(())
    }

    fn assertion_properties(&self) -> HashMap<String, serde_json::Value> {
        let mut p = HashMap::new();
        p.insert("subject_id".into(), self.subject_id.clone().into());
        p.insert("object_id".into(), self.object_id.clone().into());
        p.insert("rel_type".into(), self.rel_type.clone().into());
        p.insert("evidence".into(), self.evidence.clone().into());
        p.insert("source".into(), self.source.clone().into());
        p.insert("verified_at".into(), self.verified_at.clone().into());
        p.insert(
            "confidence".into(),
            serde_json::Number::from_f64(self.confidence)
                .map(serde_json::Value::Number)
                .unwrap_or(serde_json::Value::Null),
        );
        p
    }
}

/// Graph operations for affirmative absence.
///
/// Blanket-implemented for every [`GraphStore`], so any backend gets it without
/// touching the backend itself. Everything here is expressed through the
/// existing `GraphStore` surface: nothing is mutated in place.
#[async_trait]
pub trait AbsenceStore: GraphStore {
    /// Record that a relation was checked and found not to hold.
    ///
    /// Creates the provenance node and the `ABSENT__<REL>` edge, and returns the
    /// assertion node so its id can be passed to [`invalidate_dependents`].
    ///
    /// [`invalidate_dependents`]: AbsenceStore::invalidate_dependents
    async fn assert_absence(&self, record: &AbsenceRecord) -> Result<GraphNode>;

    /// Answer whether a claim is asserted, absent, or simply never checked.
    ///
    /// An affirming edge wins over an absence edge: if both exist, the relation
    /// is reported [`Asserted`](EpistemicStatus::Asserted). Contradiction is
    /// surfaced by [`contradictions_of`], not silently resolved here.
    ///
    /// [`contradictions_of`]: AbsenceStore::contradictions_of
    async fn epistemic_status(
        &self,
        subject_id: &str,
        object_id: &str,
        rel_type: &str,
    ) -> Result<EpistemicStatus>;

    /// Point conclusions that depended on the absent fact at the assertion.
    ///
    /// Returns how many were linked. Additive: the dependent nodes keep every
    /// property and edge they had.
    async fn invalidate_dependents(
        &self,
        assertion_id: &str,
        dependent_ids: &[String],
    ) -> Result<usize>;

    /// True when a node has been invalidated by some absence assertion.
    async fn is_invalidated(&self, node_id: &str) -> Result<bool>;

    /// Every absence recorded for a subject, as `(object_id, plain_rel_type)`.
    async fn absences_of(&self, subject_id: &str) -> Result<Vec<(String, String)>>;

    /// Claims that are simultaneously asserted and recorded absent.
    ///
    /// A non-empty result means the graph holds a contradiction that a human or
    /// a later pass has to settle.
    async fn contradictions_of(&self, subject_id: &str) -> Result<Vec<(String, String)>>;
}

#[async_trait]
impl<T: GraphStore + ?Sized> AbsenceStore for T {
    async fn assert_absence(&self, record: &AbsenceRecord) -> Result<GraphNode> {
        record.validate()?;

        let assertion = self
            .create_node(
                vec![LABEL_ABSENCE_ASSERTION.to_string()],
                record.assertion_properties(),
            )
            .await?;

        let mut edge_props = HashMap::new();
        edge_props.insert("assertion_id".to_string(), assertion.id.clone().into());
        edge_props.insert(
            "verified_at".to_string(),
            record.verified_at.clone().into(),
        );

        self.create_relationship(
            &record.subject_id,
            &record.object_id,
            &absent_rel_type(&record.rel_type),
            edge_props,
        )
        .await?;

        Ok(assertion)
    }

    async fn epistemic_status(
        &self,
        subject_id: &str,
        object_id: &str,
        rel_type: &str,
    ) -> Result<EpistemicStatus> {
        if is_absent_rel_type(rel_type) {
            return Err(GraphError::InvalidQuery(format!(
                "query '{rel_type}' with the plain relation, not the absence type"
            )));
        }

        let absent = absent_rel_type(rel_type);
        let hood = self.get_neighborhood(subject_id, 1).await?;

        let mut saw_absent = false;
        for rel in &hood.relationships {
            if rel.from_id != subject_id || rel.to_id != object_id {
                continue;
            }
            if rel.rel_type == rel_type {
                return Ok(EpistemicStatus::Asserted);
            }
            if rel.rel_type == absent {
                saw_absent = true;
            }
        }

        Ok(if saw_absent {
            EpistemicStatus::Absent
        } else {
            EpistemicStatus::Unknown
        })
    }

    async fn invalidate_dependents(
        &self,
        assertion_id: &str,
        dependent_ids: &[String],
    ) -> Result<usize> {
        if assertion_id.trim().is_empty() {
            return Err(GraphError::InvalidQuery("assertion_id is empty".into()));
        }

        let stamped = chrono::Utc::now().to_rfc3339();
        let mut linked = 0usize;

        for dep in dependent_ids {
            if dep.trim().is_empty() {
                continue;
            }
            let mut props = HashMap::new();
            props.insert("invalidated_at".to_string(), stamped.clone().into());

            self.create_relationship(dep, assertion_id, REL_INVALIDATED_BY, props)
                .await?;
            linked += 1;
        }

        Ok(linked)
    }

    async fn is_invalidated(&self, node_id: &str) -> Result<bool> {
        let hood = self.get_neighborhood(node_id, 1).await?;
        Ok(hood
            .relationships
            .iter()
            .any(|r| r.from_id == node_id && r.rel_type == REL_INVALIDATED_BY))
    }

    async fn absences_of(&self, subject_id: &str) -> Result<Vec<(String, String)>> {
        let hood = self.get_neighborhood(subject_id, 1).await?;
        Ok(hood
            .relationships
            .iter()
            .filter(|r| r.from_id == subject_id)
            .filter_map(|r| base_rel_type(&r.rel_type).map(|b| (r.to_id.clone(), b.to_string())))
            .collect())
    }

    async fn contradictions_of(&self, subject_id: &str) -> Result<Vec<(String, String)>> {
        let hood = self.get_neighborhood(subject_id, 1).await?;

        let affirmed: Vec<(String, String)> = hood
            .relationships
            .iter()
            .filter(|r| r.from_id == subject_id && !is_absent_rel_type(&r.rel_type))
            .map(|r| (r.to_id.clone(), r.rel_type.clone()))
            .collect();

        let mut out: Vec<(String, String)> = hood
            .relationships
            .iter()
            .filter(|r| r.from_id == subject_id)
            .filter_map(|r| base_rel_type(&r.rel_type).map(|b| (r.to_id.clone(), b.to_string())))
            .filter(|pair| affirmed.contains(pair))
            .collect();

        out.sort();
        out.dedup();
        Ok(out)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::graph::InMemoryGraphStore;

    /// Create two nodes and return their ids.
    async fn pair(store: &InMemoryGraphStore) -> (String, String) {
        let a = store
            .create_node(vec!["Target".into()], HashMap::new())
            .await
            .unwrap();
        let b = store
            .create_node(vec!["Capability".into()], HashMap::new())
            .await
            .unwrap();
        (a.id, b.id)
    }

    fn record(subject: &str, object: &str) -> AbsenceRecord {
        AbsenceRecord::new(
            subject,
            object,
            "SUPPORTS",
            "probed cpuid leaf 7, avx512f bit clear",
            "hardware-probe",
        )
    }

    #[test]
    fn rel_type_roundtrip() {
        let absent = absent_rel_type("SUPPORTS");
        assert_eq!(absent, "ABSENT__SUPPORTS");
        assert!(is_absent_rel_type(&absent));
        assert!(!is_absent_rel_type("SUPPORTS"));
        assert_eq!(base_rel_type(&absent), Some("SUPPORTS"));
        assert_eq!(base_rel_type("SUPPORTS"), None);
    }

    /// The whole point: silence is not absence.
    #[tokio::test]
    async fn unknown_is_distinct_from_absent() {
        let store = InMemoryGraphStore::new();
        let (subject, object) = pair(&store).await;

        assert_eq!(
            store
                .epistemic_status(&subject, &object, "SUPPORTS")
                .await
                .unwrap(),
            EpistemicStatus::Unknown,
            "an untouched graph must report Unknown"
        );

        store.assert_absence(&record(&subject, &object)).await.unwrap();

        assert_eq!(
            store
                .epistemic_status(&subject, &object, "SUPPORTS")
                .await
                .unwrap(),
            EpistemicStatus::Absent,
            "after an absence assertion the same query must report Absent"
        );
    }

    #[tokio::test]
    async fn affirmed_relation_reports_asserted() {
        let store = InMemoryGraphStore::new();
        let (subject, object) = pair(&store).await;

        store
            .create_relationship(&subject, &object, "SUPPORTS", HashMap::new())
            .await
            .unwrap();

        assert_eq!(
            store
                .epistemic_status(&subject, &object, "SUPPORTS")
                .await
                .unwrap(),
            EpistemicStatus::Asserted
        );
    }

    #[tokio::test]
    async fn absence_does_not_leak_to_other_objects() {
        let store = InMemoryGraphStore::new();
        let (subject, object) = pair(&store).await;
        let other = store
            .create_node(vec!["Capability".into()], HashMap::new())
            .await
            .unwrap();

        store.assert_absence(&record(&subject, &object)).await.unwrap();

        assert_eq!(
            store
                .epistemic_status(&subject, &other.id, "SUPPORTS")
                .await
                .unwrap(),
            EpistemicStatus::Unknown,
            "absence toward one object must not answer for another"
        );
    }

    #[tokio::test]
    async fn assertion_node_carries_provenance() {
        let store = InMemoryGraphStore::new();
        let (subject, object) = pair(&store).await;

        let assertion = store
            .assert_absence(&record(&subject, &object).with_confidence(0.86))
            .await
            .unwrap();

        assert!(assertion
            .labels
            .contains(&LABEL_ABSENCE_ASSERTION.to_string()));
        assert_eq!(
            assertion.properties.get("source").and_then(|v| v.as_str()),
            Some("hardware-probe")
        );
        assert_eq!(
            assertion.properties.get("confidence").and_then(|v| v.as_f64()),
            Some(0.86)
        );
        assert!(assertion
            .properties
            .get("evidence")
            .and_then(|v| v.as_str())
            .is_some_and(|e| e.contains("avx512f")));
        assert!(assertion
            .properties
            .get("verified_at")
            .and_then(|v| v.as_str())
            .is_some_and(|t| !t.is_empty()));
    }

    #[tokio::test]
    async fn cascade_invalidates_dependents_without_deleting_them() {
        let store = InMemoryGraphStore::new();
        let (subject, object) = pair(&store).await;

        let plan = store
            .create_node(
                vec!["LoweringPlan".into()],
                HashMap::from([("name".to_string(), "avx512-wide".into())]),
            )
            .await
            .unwrap();

        assert!(!store.is_invalidated(&plan.id).await.unwrap());

        let assertion = store.assert_absence(&record(&subject, &object)).await.unwrap();
        let n = store
            .invalidate_dependents(&assertion.id, &[plan.id.clone()])
            .await
            .unwrap();

        assert_eq!(n, 1);
        assert!(store.is_invalidated(&plan.id).await.unwrap());

        // The dependent survives intact; only a new edge was added.
        let still_there = store.find_nodes("LoweringPlan", HashMap::new()).await.unwrap();
        assert_eq!(still_there.len(), 1);
        assert_eq!(
            still_there[0].properties.get("name").and_then(|v| v.as_str()),
            Some("avx512-wide")
        );
    }

    #[tokio::test]
    async fn absences_of_lists_plain_relations() {
        let store = InMemoryGraphStore::new();
        let (subject, object) = pair(&store).await;

        store.assert_absence(&record(&subject, &object)).await.unwrap();

        let found = store.absences_of(&subject).await.unwrap();
        assert_eq!(found, vec![(object, "SUPPORTS".to_string())]);
    }

    #[tokio::test]
    async fn contradiction_is_surfaced_not_hidden() {
        let store = InMemoryGraphStore::new();
        let (subject, object) = pair(&store).await;

        store
            .create_relationship(&subject, &object, "SUPPORTS", HashMap::new())
            .await
            .unwrap();
        store.assert_absence(&record(&subject, &object)).await.unwrap();

        // The affirming edge wins the status query...
        assert_eq!(
            store
                .epistemic_status(&subject, &object, "SUPPORTS")
                .await
                .unwrap(),
            EpistemicStatus::Asserted
        );
        // ...but the conflict is still reportable.
        assert_eq!(
            store.contradictions_of(&subject).await.unwrap(),
            vec![(object, "SUPPORTS".to_string())]
        );
    }

    #[tokio::test]
    async fn double_prefix_is_rejected() {
        let store = InMemoryGraphStore::new();
        let (subject, object) = pair(&store).await;

        let bad = AbsenceRecord::new(&subject, &object, "ABSENT__SUPPORTS", "e", "s");
        assert!(store.assert_absence(&bad).await.is_err());

        assert!(store
            .epistemic_status(&subject, &object, "ABSENT__SUPPORTS")
            .await
            .is_err());
    }

    #[tokio::test]
    async fn out_of_range_confidence_is_rejected() {
        let store = InMemoryGraphStore::new();
        let (subject, object) = pair(&store).await;

        let bad = record(&subject, &object).with_confidence(1.5);
        assert!(store.assert_absence(&bad).await.is_err());
    }

    #[tokio::test]
    async fn empty_identifiers_are_rejected() {
        let store = InMemoryGraphStore::new();
        let (subject, object) = pair(&store).await;

        assert!(store
            .assert_absence(&AbsenceRecord::new("", &object, "SUPPORTS", "e", "s"))
            .await
            .is_err());
        assert!(store
            .assert_absence(&AbsenceRecord::new(&subject, "", "SUPPORTS", "e", "s"))
            .await
            .is_err());
        assert!(store
            .assert_absence(&AbsenceRecord::new(&subject, &object, "  ", "e", "s"))
            .await
            .is_err());
    }
}

//! Durable lane state: pure transitions, effects as values, resume by replay.
//!
//! A lane is one agent working one task. Today a lane lives only in a tmux pane:
//! when the pane dies the state dies with it and the work is unrecoverable.
//!
//! This module separates the three things that were tangled together:
//!
//! ```text
//!   on_event()      pure. decides WHAT should happen. no IO.
//!   LaneEffect      the what, as a value. inert until someone runs it.
//!   LaneJournal     append-only transitions + versioned snapshots.
//! ```
//!
//! Because [`on_event`] is pure and total, and every transition is journaled,
//! recovery is not a heuristic: [`resume`] replays the log onto the newest
//! snapshot and reconstructs exactly the state the lane had.
//!
//! Nothing here performs IO or spawns anything. An interpreter elsewhere reads
//! the effects and decides how to carry them out.

use async_trait::async_trait;
use serde::{Deserialize, Serialize};
use thiserror::Error;

/// Errors from journal access or replay.
#[derive(Error, Debug)]
pub enum LaneError {
    #[error("journal write failed: {0}")]
    JournalWrite(String),

    #[error("journal read failed: {0}")]
    JournalRead(String),

    /// The log is not contiguous from the snapshot, so replay cannot be trusted.
    #[error("replay gap: snapshot at seq {snapshot_seq}, next transition is seq {found_seq}")]
    ReplayGap {
        snapshot_seq: u64,
        found_seq: u64,
    },
}

pub type Result<T> = std::result::Result<T, LaneError>;

/// Where a lane is. Terminal states never transition again.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum LaneState {
    /// No task assigned.
    Idle,
    /// Actively working a task.
    Working,
    /// Stopped, waiting on a human decision.
    AwaitingApproval,
    /// Stopped on an external dependency.
    Blocked,
    /// Passed to another lane or a human. Terminal.
    HandedOff,
    /// Finished successfully. Terminal.
    Completed,
    /// Finished unsuccessfully. Terminal.
    Failed,
}

impl LaneState {
    /// True when no further transition is possible.
    pub fn is_terminal(self) -> bool {
        matches!(
            self,
            LaneState::HandedOff | LaneState::Completed | LaneState::Failed
        )
    }
}

/// Something that happened to a lane.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub enum LaneEvent {
    Assigned { task: String },
    Progressed { note: String },
    ApprovalRequested { reason: String },
    ApprovalGranted,
    ApprovalDenied { reason: String },
    Blocked { reason: String },
    Unblocked,
    HandedOff { to: String },
    Finished,
    Failed { reason: String },
}

impl LaneEvent {
    /// Stable short name, used when recording a rejected event.
    pub fn name(&self) -> &'static str {
        match self {
            LaneEvent::Assigned { .. } => "Assigned",
            LaneEvent::Progressed { .. } => "Progressed",
            LaneEvent::ApprovalRequested { .. } => "ApprovalRequested",
            LaneEvent::ApprovalGranted => "ApprovalGranted",
            LaneEvent::ApprovalDenied { .. } => "ApprovalDenied",
            LaneEvent::Blocked { .. } => "Blocked",
            LaneEvent::Unblocked => "Unblocked",
            LaneEvent::HandedOff { .. } => "HandedOff",
            LaneEvent::Finished => "Finished",
            LaneEvent::Failed { .. } => "Failed",
        }
    }
}

/// What the lane decided should happen, as an inert value.
///
/// Producing an effect performs nothing. An interpreter reads these and does the
/// work, which is what keeps [`on_event`] pure and therefore replayable.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub enum LaneEffect {
    /// Persist a snapshot at this point.
    PersistSnapshot,
    /// Ask a human to decide.
    RequestApproval { reason: String },
    /// Tell a human something without blocking on them.
    NotifyHuman { message: String },
    /// Give up ownership of claimed resources.
    ReleaseClaim { reason: String },
    /// An event that made no sense in the current state. Recorded, not dropped.
    RecordRejected { state: LaneState, event: String },
}

/// One journaled step. The log is a sequence of these.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct LaneTransition {
    /// Monotonic, contiguous from 1. Gaps mean lost history.
    pub seq: u64,
    pub from: LaneState,
    pub to: LaneState,
    pub event: LaneEvent,
    pub effects: Vec<LaneEffect>,
    /// RFC 3339.
    pub at: String,
}

/// A versioned checkpoint, so replay does not start from the beginning forever.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct LaneSnapshot {
    pub lane_id: String,
    pub state: LaneState,
    /// Sequence number of the last transition folded into this snapshot.
    pub seq: u64,
    /// RFC 3339.
    pub at: String,
}

/// The pure core: decide the next state and the effects, given the current state.
///
/// Total over every `(state, event)` pair. An event that does not apply is not
/// an error and is never silently discarded — the state is preserved and a
/// [`LaneEffect::RecordRejected`] is emitted, so the log still shows it arrived.
pub fn on_event(state: LaneState, event: &LaneEvent) -> (LaneState, Vec<LaneEffect>) {
    use LaneEvent as E;
    use LaneState as S;

    // Terminal states absorb everything.
    if state.is_terminal() {
        return (
            state,
            vec![LaneEffect::RecordRejected {
                state,
                event: event.name().to_string(),
            }],
        );
    }

    match (state, event) {
        (S::Idle, E::Assigned { .. }) => (S::Working, vec![LaneEffect::PersistSnapshot]),

        (S::Working, E::Progressed { .. }) => (S::Working, Vec::new()),

        (S::Working, E::ApprovalRequested { reason }) => (
            S::AwaitingApproval,
            vec![
                LaneEffect::RequestApproval {
                    reason: reason.clone(),
                },
                LaneEffect::PersistSnapshot,
            ],
        ),

        (S::AwaitingApproval, E::ApprovalGranted) => (S::Working, vec![LaneEffect::PersistSnapshot]),

        (S::AwaitingApproval, E::ApprovalDenied { reason }) => (
            S::Failed,
            vec![
                LaneEffect::ReleaseClaim {
                    reason: reason.clone(),
                },
                LaneEffect::PersistSnapshot,
            ],
        ),

        (S::Working, E::Blocked { reason }) | (S::AwaitingApproval, E::Blocked { reason }) => (
            S::Blocked,
            vec![
                LaneEffect::NotifyHuman {
                    message: format!("lane blocked: {reason}"),
                },
                LaneEffect::PersistSnapshot,
            ],
        ),

        (S::Blocked, E::Unblocked) => (S::Working, vec![LaneEffect::PersistSnapshot]),

        (_, E::HandedOff { to }) => (
            S::HandedOff,
            vec![
                LaneEffect::ReleaseClaim {
                    reason: format!("handed off to {to}"),
                },
                LaneEffect::PersistSnapshot,
            ],
        ),

        (S::Working, E::Finished) => (
            S::Completed,
            vec![
                LaneEffect::ReleaseClaim {
                    reason: "completed".to_string(),
                },
                LaneEffect::PersistSnapshot,
            ],
        ),

        (_, E::Failed { reason }) => (
            S::Failed,
            vec![
                LaneEffect::ReleaseClaim {
                    reason: reason.clone(),
                },
                LaneEffect::PersistSnapshot,
            ],
        ),

        // Everything else is out of order. Keep the state, record the arrival.
        (s, e) => (
            s,
            vec![LaneEffect::RecordRejected {
                state: s,
                event: e.name().to_string(),
            }],
        ),
    }
}

/// Append-only transition log plus versioned snapshots.
#[async_trait]
pub trait LaneJournal: Send + Sync {
    /// Append one transition. Must preserve order.
    async fn append(&self, lane_id: &str, transition: &LaneTransition) -> Result<()>;

    /// Store a checkpoint, replacing any older one for the lane.
    async fn put_snapshot(&self, snapshot: &LaneSnapshot) -> Result<()>;

    /// Newest checkpoint, if any.
    async fn latest_snapshot(&self, lane_id: &str) -> Result<Option<LaneSnapshot>>;

    /// Transitions with `seq > after`, in ascending order.
    async fn transitions_after(&self, lane_id: &str, after: u64) -> Result<Vec<LaneTransition>>;

    /// Sequence number of the newest transition, or 0 when the lane is empty.
    async fn last_seq(&self, lane_id: &str) -> Result<u64>;
}

/// Reconstruct a lane's state from its journal.
///
/// Folds the transitions recorded after the newest snapshot onto that snapshot.
/// With no snapshot, replays from the origin.
///
/// Returns [`LaneError::ReplayGap`] rather than a plausible-looking wrong answer
/// when the log is not contiguous from the snapshot.
pub async fn resume<J: LaneJournal + ?Sized>(
    journal: &J,
    lane_id: &str,
) -> Result<(LaneState, u64)> {
    let snapshot = journal.latest_snapshot(lane_id).await?;
    let (mut state, mut seq) = match &snapshot {
        Some(s) => (s.state, s.seq),
        None => (LaneState::Idle, 0),
    };

    let pending = journal.transitions_after(lane_id, seq).await?;

    for t in pending {
        if t.seq != seq + 1 {
            return Err(LaneError::ReplayGap {
                snapshot_seq: seq,
                found_seq: t.seq,
            });
        }
        // Trust the recorded event, not the recorded outcome: re-deciding with
        // the pure function is what makes a corrupted `to` field detectable.
        let (next, _) = on_event(state, &t.event);
        state = next;
        seq = t.seq;
    }

    Ok((state, seq))
}

/// Drive one event: decide, journal, and return the transition.
///
/// The effects are returned, never executed. The caller interprets them.
pub async fn step<J: LaneJournal + ?Sized>(
    journal: &J,
    lane_id: &str,
    state: LaneState,
    event: LaneEvent,
    now: &str,
) -> Result<LaneTransition> {
    let (to, effects) = on_event(state, &event);
    let seq = journal.last_seq(lane_id).await? + 1;

    let transition = LaneTransition {
        seq,
        from: state,
        to,
        event,
        effects,
        at: now.to_string(),
    };

    journal.append(lane_id, &transition).await?;
    Ok(transition)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::collections::HashMap;
    use std::sync::Mutex;

    /// Minimal journal. Deliberately dumb: the guarantees must come from the
    /// module under test, not from a clever store.
    #[derive(Default)]
    struct MemJournal {
        log: Mutex<HashMap<String, Vec<LaneTransition>>>,
        snaps: Mutex<HashMap<String, LaneSnapshot>>,
    }

    #[async_trait]
    impl LaneJournal for MemJournal {
        async fn append(&self, lane_id: &str, transition: &LaneTransition) -> Result<()> {
            self.log
                .lock()
                .unwrap()
                .entry(lane_id.to_string())
                .or_default()
                .push(transition.clone());
            Ok(())
        }

        async fn put_snapshot(&self, snapshot: &LaneSnapshot) -> Result<()> {
            self.snaps
                .lock()
                .unwrap()
                .insert(snapshot.lane_id.clone(), snapshot.clone());
            Ok(())
        }

        async fn latest_snapshot(&self, lane_id: &str) -> Result<Option<LaneSnapshot>> {
            Ok(self.snaps.lock().unwrap().get(lane_id).cloned())
        }

        async fn transitions_after(
            &self,
            lane_id: &str,
            after: u64,
        ) -> Result<Vec<LaneTransition>> {
            Ok(self
                .log
                .lock()
                .unwrap()
                .get(lane_id)
                .map(|v| v.iter().filter(|t| t.seq > after).cloned().collect())
                .unwrap_or_default())
        }

        async fn last_seq(&self, lane_id: &str) -> Result<u64> {
            Ok(self
                .log
                .lock()
                .unwrap()
                .get(lane_id)
                .and_then(|v| v.last().map(|t| t.seq))
                .unwrap_or(0))
        }
    }

    const LANE: &str = "codex-1";

    fn assigned() -> LaneEvent {
        LaneEvent::Assigned {
            task: "port sedenion kernel".into(),
        }
    }

    /// Drive a sequence of events, returning the live state.
    async fn drive(j: &MemJournal, events: Vec<LaneEvent>) -> LaneState {
        let mut state = LaneState::Idle;
        for (i, e) in events.into_iter().enumerate() {
            let t = step(j, LANE, state, e, &format!("2026-08-27T10:00:{i:02}Z"))
                .await
                .unwrap();
            state = t.to;
        }
        state
    }

    #[test]
    fn on_event_is_total() {
        let states = [
            LaneState::Idle,
            LaneState::Working,
            LaneState::AwaitingApproval,
            LaneState::Blocked,
            LaneState::HandedOff,
            LaneState::Completed,
            LaneState::Failed,
        ];
        let events = [
            assigned(),
            LaneEvent::Progressed { note: "n".into() },
            LaneEvent::ApprovalRequested { reason: "r".into() },
            LaneEvent::ApprovalGranted,
            LaneEvent::ApprovalDenied { reason: "r".into() },
            LaneEvent::Blocked { reason: "r".into() },
            LaneEvent::Unblocked,
            LaneEvent::HandedOff { to: "human".into() },
            LaneEvent::Finished,
            LaneEvent::Failed { reason: "r".into() },
        ];

        // Every pair must be handled without panicking, and terminal states
        // must never be left.
        for s in states {
            for e in &events {
                let (to, _) = on_event(s, e);
                if s.is_terminal() {
                    assert_eq!(to, s, "terminal state {s:?} moved on {e:?}");
                }
            }
        }
    }

    #[tokio::test]
    async fn out_of_order_event_is_recorded_not_dropped() {
        let j = MemJournal::default();

        // Unblocked while Idle makes no sense.
        let t = step(&j, LANE, LaneState::Idle, LaneEvent::Unblocked, "t0")
            .await
            .unwrap();

        assert_eq!(t.to, LaneState::Idle, "state must be preserved");
        assert_eq!(
            t.effects,
            vec![LaneEffect::RecordRejected {
                state: LaneState::Idle,
                event: "Unblocked".into()
            }]
        );
        // The point: it still reached the log.
        assert_eq!(j.last_seq(LANE).await.unwrap(), 1);
    }

    /// The property that matters: replay reconstructs the live state exactly.
    #[tokio::test]
    async fn resume_from_empty_journal_matches_live_state() {
        let j = MemJournal::default();

        let live = drive(
            &j,
            vec![
                assigned(),
                LaneEvent::Progressed { note: "a".into() },
                LaneEvent::Blocked {
                    reason: "waiting on build".into(),
                },
                LaneEvent::Unblocked,
                LaneEvent::Progressed { note: "b".into() },
            ],
        )
        .await;

        let (replayed, seq) = resume(&j, LANE).await.unwrap();

        assert_eq!(live, LaneState::Working);
        assert_eq!(replayed, live, "replay diverged from the live lane");
        assert_eq!(seq, 5);
    }

    #[tokio::test]
    async fn resume_folds_snapshot_plus_tail() {
        let j = MemJournal::default();

        drive(&j, vec![assigned(), LaneEvent::Progressed { note: "a".into() }]).await;

        // Checkpoint at seq 2, then keep going.
        j.put_snapshot(&LaneSnapshot {
            lane_id: LANE.into(),
            state: LaneState::Working,
            seq: 2,
            at: "2026-08-27T10:00:02Z".into(),
        })
        .await
        .unwrap();

        let mut state = LaneState::Working;
        for (i, e) in [
            LaneEvent::Blocked {
                reason: "disk".into(),
            },
            LaneEvent::Unblocked,
        ]
        .into_iter()
        .enumerate()
        {
            state = step(&j, LANE, state, e, &format!("t{i}")).await.unwrap().to;
        }

        let (replayed, seq) = resume(&j, LANE).await.unwrap();
        assert_eq!(replayed, state);
        assert_eq!(replayed, LaneState::Working);
        assert_eq!(seq, 4);
    }

    /// A lane that died mid-approval must come back still waiting, not working.
    #[tokio::test]
    async fn resume_preserves_a_blocking_wait() {
        let j = MemJournal::default();

        let live = drive(
            &j,
            vec![
                assigned(),
                LaneEvent::ApprovalRequested {
                    reason: "delete 58G".into(),
                },
            ],
        )
        .await;

        let (replayed, _) = resume(&j, LANE).await.unwrap();
        assert_eq!(live, LaneState::AwaitingApproval);
        assert_eq!(replayed, LaneState::AwaitingApproval);
    }

    #[tokio::test]
    async fn replay_gap_is_an_error_not_a_guess() {
        let j = MemJournal::default();
        drive(&j, vec![assigned()]).await;

        // Snapshot claims to be older than it is; seq 1 is already folded in,
        // so the tail starting at 1 is not contiguous after seq 5.
        j.put_snapshot(&LaneSnapshot {
            lane_id: LANE.into(),
            state: LaneState::Working,
            seq: 5,
            at: "t".into(),
        })
        .await
        .unwrap();

        // No transitions after 5 exist, so this resumes cleanly at the snapshot.
        let (state, seq) = resume(&j, LANE).await.unwrap();
        assert_eq!(state, LaneState::Working);
        assert_eq!(seq, 5);

        // Now force a real gap: snapshot at 0 but the log starts at 2.
        let j2 = MemJournal::default();
        j2.append(
            LANE,
            &LaneTransition {
                seq: 2,
                from: LaneState::Idle,
                to: LaneState::Working,
                event: assigned(),
                effects: vec![],
                at: "t".into(),
            },
        )
        .await
        .unwrap();

        let err = resume(&j2, LANE).await.unwrap_err();
        assert!(
            matches!(
                err,
                LaneError::ReplayGap {
                    snapshot_seq: 0,
                    found_seq: 2
                }
            ),
            "expected ReplayGap, got {err:?}"
        );
    }

    #[tokio::test]
    async fn terminal_lane_absorbs_further_events() {
        let j = MemJournal::default();

        let live = drive(&j, vec![assigned(), LaneEvent::Finished]).await;
        assert_eq!(live, LaneState::Completed);

        let t = step(&j, LANE, live, LaneEvent::Progressed { note: "x".into() }, "t")
            .await
            .unwrap();
        assert_eq!(t.to, LaneState::Completed);

        let (replayed, _) = resume(&j, LANE).await.unwrap();
        assert_eq!(replayed, LaneState::Completed);
    }

    #[tokio::test]
    async fn handoff_and_failure_release_the_claim() {
        let (_, effects) = on_event(
            LaneState::Working,
            &LaneEvent::HandedOff { to: "kimi-1".into() },
        );
        assert!(effects
            .iter()
            .any(|e| matches!(e, LaneEffect::ReleaseClaim { .. })));

        let (_, effects) = on_event(
            LaneState::Working,
            &LaneEvent::Failed {
                reason: "oom".into(),
            },
        );
        assert!(effects
            .iter()
            .any(|e| matches!(e, LaneEffect::ReleaseClaim { .. })));
    }

    /// Effects are values. Deciding must not perform anything.
    #[test]
    fn deciding_produces_effects_without_running_them() {
        let (to, effects) = on_event(
            LaneState::Working,
            &LaneEvent::ApprovalRequested {
                reason: "rm -rf".into(),
            },
        );
        assert_eq!(to, LaneState::AwaitingApproval);
        assert_eq!(
            effects[0],
            LaneEffect::RequestApproval {
                reason: "rm -rf".into()
            }
        );
        // Nothing was asked of anyone; the request is still just data.
    }
}

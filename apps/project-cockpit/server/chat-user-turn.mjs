import { contractFailure, ErrorCode } from './contract.mjs';
import { ingestPersonalTurn } from './memory-ingest.mjs';

// A generation prompt is not a human assertion. Never recover a human turn by
// splitting delimiters: context and the user's own text can contain the same ones.
export function readOriginalUserTurn(body = {}) {
  if (body.user_turn == null) return null;
  const turn = body.user_turn;
  if (typeof turn !== 'object' || Array.isArray(turn) ||
      !['id', 'session_id', 'content', 'occurred_at'].every(k => typeof turn[k] === 'string' && turn[k].trim()) ||
      !Number.isFinite(Date.parse(turn.occurred_at))) {
    throw contractFailure(ErrorCode.BAD_REQUEST, 'user_turn requires id, session_id, content and occurred_at');
  }
  return { id: turn.id, sessionId: turn.session_id, content: turn.content, occurredAt: turn.occurred_at };
}

export async function capturePersonalChatTurn(body, assistantText, deps = {}) {
  const turn = readOriginalUserTurn(body);
  if (!turn) return { status: 'skipped', reason: 'original_user_turn_unavailable' };
  const { ingestFn = ingestPersonalTurn, ...ingestDeps } = deps;
  return ingestFn({
    sessionId: turn.sessionId, turnId: turn.id, userText: turn.content, assistantText,
    clientTime: turn.occurredAt, timezone: body.timezone,
    stateOccurredAt: body.state_occurred_at, stateAnchor: body.state_anchor,
  }, ingestDeps);
}

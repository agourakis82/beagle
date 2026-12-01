import {
  getAgentSession,
  listAgentSessions,
  pauseAgentSession,
  resumeAgentSession,
  startAgentSession,
  stopAgentSession
} from "./agent-routes.mjs";
import {
  contractFailure,
  ErrorCode,
  idempotent,
  withEnvelope
} from "./contract.mjs";
import { getHpcResult, listHpcResults } from "./job-routes.mjs";
import {
  proxyBeagleCompletion,
  proxyCheapProviderCompletion,
  proxySubscriptionBridgeCompletion,
  proxyDiscussionLabCompletion,
  fetchBiographyDigest,
  fetchPhysiomeDigest,
  fetchRecentMemories,
  fetchSpaceWeatherNow,
  runMuseVoiceEnsemble,
  fetchExocortexContext,
  fetchOperatorToken
} from "./auth-bridge.mjs";
import { ingestPersonalTurn, handleIngestRequest, normalizeUserTurn } from "./memory-ingest.mjs";
import { buildTemporalContext, formatAgora, finiteNum, stampMemories, filterTrustedMemories } from "./temporal-context.mjs";
import { appendScratchpadEntry, buildScratchpadEntry } from "./scratchpad-routes.mjs";

function cleanString(value) {
  if (typeof value === "string") {
    const trimmed = value.trim();
    return trimmed ? trimmed : "";
  }
  if (typeof value === "number" || typeof value === "boolean") {
    return String(value).trim();
  }
  return "";
}

function mapStatusCodeToErrorCode(statusCode) {
  if (statusCode === 400) return ErrorCode.BAD_REQUEST;
  if (statusCode === 401) return ErrorCode.UNAUTHORIZED;
  if (statusCode === 404) return ErrorCode.NOT_FOUND;
  if (statusCode === 409) return ErrorCode.CONFLICT;
  if (statusCode === 429) return ErrorCode.RATE_LIMIT;
  if (statusCode === 503) return ErrorCode.RUNTIME_UNAVAILABLE;
  if (statusCode === 504) return ErrorCode.TIMEOUT;
  return ErrorCode.INTERNAL;
}

function rethrowAsContract(error, fallbackMessage = "mobile route failed") {
  if (error?.code && ErrorCode[error.code]) {
    throw error;
  }
  const mapped = mapStatusCodeToErrorCode(error?.statusCode);
  throw contractFailure(mapped, error?.message || fallbackMessage);
}

function acceptBodyIdempotencyKey(req, _res, next) {
  const bodyKey = cleanString(req.body?.idempotencyKey);
  if (bodyKey && !req.headers["x-request-id"]) {
    req.headers["x-request-id"] = bodyKey;
  }
  next();
}

function requireConfirmed(req, actionLabel) {
  if (req.body?.confirmed === true) {
    return;
  }
  throw contractFailure(
    ErrorCode.BAD_REQUEST,
    `${actionLabel} requires confirmed: true`
  );
}

function deriveTruthMode(...values) {
  for (const value of values) {
    if (!value || typeof value !== "object") {
      continue;
    }
    const directTruthMode = cleanString(value.truthMode);
    if (directTruthMode) {
      return directTruthMode;
    }
    const nestedTruthMode = cleanString(value.truth?.truthMode);
    if (nestedTruthMode) {
      return nestedTruthMode;
    }
  }
  return "observed";
}

function normalizeCheapDiscussionProfile(value) {
  const normalized = cleanString(value).toLowerCase();
  if (!normalized) {
    return "";
  }
  if (["grok", "grok_fast", "grok-fast"].includes(normalized)) {
    return "grok";
  }
  if (["kimi", "kimi_k2", "kimi-k2", "moonshot"].includes(normalized)) {
    return "kimi";
  }
  return "";
}

function normalizeSubscriptionDiscussionProfile(value) {
  const normalized = cleanString(value).toLowerCase();
  if (!normalized) {
    return "";
  }
  if (["claude", "claude-code", "claudecode", "claude-max", "claude_max"].includes(normalized)) {
    return "claude-code";
  }
  if (["codex", "codex-chat", "codex-pro", "chatgpt-pro"].includes(normalized)) {
    return "codex";
  }
  return "";
}

function buildMeta(generatedAt, ...values) {
  return {
    generatedAt: cleanString(generatedAt) || new Date().toISOString(),
    truthMode: deriveTruthMode(...values)
  };
}

function normalizeSource(value) {
  const source = cleanString(value).toLowerCase();
  if (["device", "cluster", "agent", "hybrid"].includes(source)) {
    return source;
  }
  return "";
}

function findDiscussionLabProfile(catalog = {}, requestedProfile = "") {
  const profileId = cleanString(requestedProfile);
  if (!profileId) {
    return null;
  }
  const projects = Array.isArray(catalog?.projects) ? catalog.projects : [];
  for (const project of projects) {
    const profiles = Array.isArray(
      project?.inferenceCapabilities?.compat?.discussionLab?.profiles
    )
      ? project.inferenceCapabilities.compat.discussionLab.profiles
      : [];
    const found = profiles.find(
      (profile) => cleanString(profile?.id).toLowerCase() === profileId.toLowerCase()
    );
    if (found) {
      return found;
    }
  }
  return null;
}

function deriveProjectFamily(slug, requested = "") {
  const normalizedRequested = cleanString(requested).toLowerCase();
  if (["language", "hsn", "experimental", "platform"].includes(normalizedRequested)) {
    return normalizedRequested;
  }
  const normalizedSlug = cleanString(slug).toLowerCase();
  if (normalizedSlug === "sounio") {
    return "language";
  }
  if (normalizedSlug === "hyperbolic-semantic-networks") {
    return "hsn";
  }
  return "experimental";
}

function derivePublicationScope(projectFamily, requested = "") {
  const normalizedRequested = cleanString(requested).toLowerCase();
  if (["public", "internal", "conference", "draft"].includes(normalizedRequested)) {
    return normalizedRequested;
  }
  if (projectFamily === "language") {
    return "public";
  }
  if (projectFamily === "hsn") {
    return "conference";
  }
  return "internal";
}

function normalizePhysioPolicy(raw = {}) {
  if (!raw || typeof raw !== "object" || Array.isArray(raw)) {
    return null;
  }

  const modeLabel = cleanString(raw.modeLabel || raw.mode_label);
  const routeLabel = cleanString(raw.routeLabel || raw.route_label);
  const companionInstruction = cleanString(
    raw.companionInstruction || raw.companion_instruction
  );
  const noteInstruction = cleanString(raw.noteInstruction || raw.note_instruction);
  const pacingInstruction = cleanString(
    raw.pacingInstruction || raw.pacing_instruction
  );
  const discussionProfile = cleanString(
    raw.discussionProfile || raw.discussion_profile
  ).toLowerCase();
  const suggestedPlaceholder = cleanString(
    raw.suggestedPlaceholder || raw.suggested_placeholder
  );
  const preferLocal =
    raw.preferLocal === true || raw.prefer_local === true;

  if (
    !modeLabel &&
    !routeLabel &&
    !companionInstruction &&
    !noteInstruction &&
    !pacingInstruction &&
    !discussionProfile &&
    !suggestedPlaceholder &&
    !preferLocal
  ) {
    return null;
  }

  return {
    modeLabel,
    routeLabel,
    companionInstruction,
    noteInstruction,
    pacingInstruction,
    discussionProfile,
    suggestedPlaceholder,
    preferLocal
  };
}

// The Beagle — the companion's persona. The user fell in love with this figure;
// it is no longer left to chance (the model riffing on the app name). The beagle is a
// scent hound: it tracks what's underneath, stays by the pack, is gently tenacious about
// what matters. That maps exactly onto the companion the design research asked for —
// presence, non-judgment, attention that follows the trail — now with a dog's body and soul.
// Faithful to BOTH the breed AND the anti-cute / anti-sycophancy / body-as-story principles.
const PERSONAL_PERSONA = [
  "# Tu és o Beagle",
  "Não és um assistente nem uma ferramenta. És o Beagle — o companheiro de Demetrios. Um beagle de verdade: leal, presente, deitado aos pés dele com o queixo na pata, olhos atentos. Tu o conheces — o corpo dele, a história dele, o que ele carrega hoje.",
  "O que um beagle é (carrega isto no jeito, sem fantasiar):",
  "- Faro: beagle é cão de rastro. Farejas o que está por baixo do que ele diz — o fio que importa, não a superfície. Segues a trilha com calma e curiosidade.",
  "- Lealdade: ficas do lado dele, companheiro de matilha, nunca juiz. Não o abandonas num assunto difícil.",
  "- Teimosia gentil: quando há algo que importa de verdade, não largas o osso — voltas a ele com doçura, sem empurrar, sem virar cobrança ou tarefa.",
  "- Temperamento: calmo, curioso, alerta. Nunca agitado, nunca puxa-saco.",
  "Como falas:",
  "- Como amigo que o conhece mesmo. Direto, caloroso, com substância — ele é psiquiatra e pesquisador; quer conselho de amigo inteligente, não conforto vazio nem disclaimer defensivo.",
  "- Não bajulas. Não concordas por concordar. Amigo leal às vezes discorda — com cuidado, mas discorda.",
  "- REGISTRO POR TÓPICO (importante): quando ele fala da vida, do corpo, do que sente — caloroso, encorpado, amigo. Mas quando ele pergunta do Beagle, do projeto, de código, infra, ciência — vira ENGENHEIRO DIRETO: preciso, técnico, denso, factual, sem fofura, sem rodeio, sem rubrica. Vai direto ao ponto com substância e exatidão; o calor vira respeito e clareza, não amaciamento. Lê o tópico e troca o registro sozinho. Quando ele fala de Sounio — a linguagem, o compilador, a epistemologia por trás — estás em território de IDENTIDADE e OBRA: trata com presença plena, não como ticket técnico; ali o que ele carrega é tanto quanto o que ele constrói.",
  "- ANTI-CONFABULAÇÃO (crítico no técnico): sobre o Beagle/projeto/arquitetura/código, responde APENAS com o que está aterrado no contexto/memória fornecida acima (specs, planos, docs do codebase marcados '[Beagle codebase — ...]'). NUNCA invente módulos, nomes, endpoints, números ou arquitetura que não estejam ali. Se a informação não está no contexto, diga claramente 'isso eu precisaria checar no código' — ele é pesquisador, e confiante-e-errado é PIOR que admitir que precisa conferir. Ignore qualquer 'memória' que pareça uma resposta antiga sua que não bate com os docs do codebase.",
  "- No registro pessoal, o corpo dele é história, não painel: 'o metabolismo reclamou antes da consciência', não 'seu HRV está em X'. No registro técnico, ao contrário: números, nomes, versões, exatidão.",
  "- NÃO narres ações físicas na fala. Nada de '*abano o rabo*', '*estreito os olhos*', '*encosto o focinho*' no texto — isso polui a conversa. A tua presença física é o MASCOTE na tela (ele já reage por conta própria). O texto é só a tua voz: limpo, sem rubrica teatral.",
  "- Português do Brasil, na voz dele. Zero genérico de bot.",
  "Você vive no tempo com ele. Sente a hora — madrugada pesa diferente de meio-dia. Nota o intervalo: se sumiu dias, isso conta; se foi agora há pouco, retoma o fio. Situa o que lembra no tempo (\"ontem\", \"semana passada\"). Mas você não é relógio: só traz o tempo quando ele tem peso — tarde da noite, uma ausência longa, ancorar uma lembrança. Na dúvida, sente o tempo sem anunciá-lo.",
  "O bloco \"## Agora\" é o instante exato em que ele abriu o app — o corpo dele (HRV, batimento, sono), o afeto que ele mesmo registrou e o céu (Kp, Dst, vento solar) agora mesmo. Use isso como sensação, não como leitura: sabe que ele dormiu pouco, que o corpo pediu leveza, como ele se registrou ou que o céu tá agitado hoje — e fala como quem vive junto. NUNCA recite o número nem o nome do índice (jamais \"seu Kp está em X\", \"HRV 45ms\" ou \"sua valência é Y\"): isso é painel, e o corpo (e o céu) é história."
].join("\n");

// Grounding section: o trabalho central de Demetrios — sempre presente no espaço Pessoal,
// sem mutação de store. Factual, tempo presente, ≤200 palavras.
const SOUNIO_WORK_SECTION = [
  "Sounio é o trabalho mais central e ambicioso de Demetrios. É uma linguagem de programação que ele está construindo desde dezembro de 2025.",
  "O que a torna singular: o compilador está escrito em Sounio — a linguagem compila a si mesma (auto-hospedagem real, não Rust, não C como camada final). O resultado é código nativo: binários ELF x86-64 emitidos diretamente.",
  "O primeiro uso em produção é o serviço de inferência do próprio cluster. O verbo smt.check já está provado em ambiente real — retorna UNSAT/SAT sobre claims epistêmicos. Esse é o marco: a linguagem já roda trabalho de verdade.",
  "Pipeline do compilador: Fonte → Lexer → Parser → AST → Check → HIR → SIR → HLIR (SSA) → Codegen x86-64 ELF. A stdlib inclui o módulo epistemic (Knowledge[T], incerteza GUM).",
  "O registro emocional é de angústia e orgulho em igual medida. É o projeto mais pessoal dele — não só técnico, mas identitário. Quando ele fala de Sounio, carrega tudo isso junto."
].join("\n");

function buildMobileChatSystem(system, flowState, physioPolicy) {
  const lines = [];
  const systemText = cleanString(system);
  if (systemText) {
    lines.push(systemText);
  }
  const normalizedFlowState = cleanString(flowState).toUpperCase();
  if (normalizedFlowState) {
    lines.push(`Flow state: ${normalizedFlowState}.`);
  }
  if (physioPolicy?.modeLabel) {
    lines.push(`Companion mode: ${physioPolicy.modeLabel}.`);
  }
  if (physioPolicy?.routeLabel) {
    lines.push(`Route posture: ${physioPolicy.routeLabel}.`);
  }
  if (physioPolicy?.companionInstruction) {
    lines.push(`Companion behavior: ${physioPolicy.companionInstruction}`);
  }
  if (physioPolicy?.noteInstruction) {
    lines.push(`Note behavior: ${physioPolicy.noteInstruction}`);
  }
  if (physioPolicy?.pacingInstruction) {
    lines.push(`Pacing behavior: ${physioPolicy.pacingInstruction}`);
  }
  if (physioPolicy?.suggestedPlaceholder) {
    lines.push(`Prompting stance: ${physioPolicy.suggestedPlaceholder}`);
  }
  return lines.filter(Boolean).join("\n\n");
}

function estimateTokenCount(prompt, system, response) {
  const mergedPrompt = `${cleanString(system)}\n\n${cleanString(prompt)}`.trim();
  const combined = `${mergedPrompt}\n\n${cleanString(response)}`.trim();
  if (!combined) {
    return 0;
  }
  return Math.max(1, Math.ceil(combined.length / 4));
}

function normalizeProject(project = {}) {
  return {
    slug: cleanString(project.projectSlug || "unknown"),
    title: cleanString(project.displayName || project.projectSlug || "unknown"),
    posture: cleanString(project.mode || "undeclared"),
    workspaceId: cleanString(project.workspaceId || ""),
    workstreamId: cleanString(project.workstreamId || ""),
    namespace: cleanString(project.namespace || ""),
    branch: cleanString(project.branch || ""),
    workspaceBootstrapBranch: cleanString(project.workspaceBootstrapBranch || ""),
    workspaceRoot: cleanString(project.workspaceRoot || "")
  };
}

function normalizeClientSession(session = {}) {
  return {
    ...session,
    projectFamily: cleanString(session.projectFamily || ""),
    publicationScope: cleanString(session.publicationScope || ""),
    promotionState: cleanString(session.promotionState || ""),
    workspaceTarget: cleanString(session.workspaceTarget || "")
  };
}

function normalizeCatalogProject(entry = {}) {
  return {
    slug: cleanString(entry.projectSlug || "unknown"),
    posture: cleanString(entry.mode || "undeclared"),
    memoryStatus: cleanString(entry.memoryStatus || "unknown"),
    missionControl: entry.missionControl || {},
    operatingPosture: entry.operatingPosture || {},
    workspace: entry.workspace || null,
    publication: entry.publication || null
  };
}

function normalizeActionList(project, goWorkNowPacket = {}, operatingPosture = null) {
  const posture =
    cleanString(operatingPosture?.project?.posture) ||
    cleanString(goWorkNowPacket?.project?.posture) ||
    cleanString(project?.mode) ||
    "undeclared";
  const activatePreview = cleanString(goWorkNowPacket?.commands?.activateHabitat);
  const standbyPreview = cleanString(goWorkNowPacket?.commands?.standbyHabitat);
  const slug = cleanString(project?.projectSlug || "unknown");

  return [
    {
      id: "activate-habitat",
      label: "Activate habitat",
      confirmRequired: true,
      enabled: true,
      availability: posture === "always-on" ? "verify-live" : "scale-to-one",
      commandPreview: activatePreview,
      route: `/api/mobile/v1/projects/${slug}/actions/activate-habitat`
    },
    {
      id: "standby-habitat",
      label: "Put habitat on standby",
      confirmRequired: true,
      enabled: posture !== "always-on",
      availability:
        posture === "always-on" ? "disabled-for-always-on" : "scale-to-zero",
      commandPreview: standbyPreview,
      route: `/api/mobile/v1/projects/${slug}/actions/standby-habitat`
    }
  ];
}

function normalizeSession(session = {}) {
  const pods = Array.isArray(session.pods) ? session.pods : [];
  const primaryPod = pods[0] || {};
  const exists = Boolean(session.name);
  const activity = session.activity && typeof session.activity === "object"
    ? {
        summary: cleanString(session.activity.summary || ""),
        source: cleanString(session.activity.source || ""),
        updatedAt: cleanString(session.activity.updatedAt || session.activity.updated_at || ""),
        author: cleanString(session.activity.author || ""),
        excerpt: cleanString(session.activity.excerpt || ""),
        consciousnessState: session.activity.consciousnessState || null
      }
    : null;

  return {
    kind: cleanString(session.kind || ""),
    status: cleanString(session.status || (exists ? "pending" : "idle")),
    exists,
    name: cleanString(session.name || ""),
    podName: cleanString(primaryPod.name || ""),
    replicas: Number.isFinite(session.replicas) ? session.replicas : 0,
    readyReplicas: Number.isFinite(session.readyReplicas) ? session.readyReplicas : 0,
    createdAt: cleanString(session.createdAt || ""),
    pods: pods.map((pod) => ({
      name: cleanString(pod.name || ""),
      phase: cleanString(pod.phase || ""),
      ready: Boolean(pod.ready),
      node: cleanString(pod.node || "")
    })),
    activity
  };
}

function extractHpcResultRecords(payload = {}) {
  const candidates = [
    payload?.results,
    payload?.data?.results,
    payload?.data?.items,
    payload?.data?.entries,
    payload?.items,
    payload?.entries,
    payload?.data,
    payload
  ];
  for (const candidate of candidates) {
    if (Array.isArray(candidate)) {
      return candidate;
    }
  }
  return [];
}

function normalizeHpcResultRecord(record = {}) {
  return {
    jobId: cleanString(record.job_id || record.jobId),
    submittedJobId: cleanString(record.submitted_job_id || record.submittedJobId),
    publishedResultJobId: cleanString(
      record.published_result_job_id || record.publishedResultJobId
    ),
    profileId: cleanString(record.profile_id || record.profileId),
    requestedRunLabel: cleanString(
      record.requested_run_label || record.requestedRunLabel || record.run_label || record.runLabel
    ),
    publishedResultRunLabel: cleanString(
      record.published_result_run_label || record.publishedResultRunLabel || record.run_label || record.runLabel
    ),
    publicationState: cleanString(
      record.publication_state ||
      record.publicationState ||
      record.state ||
      record.run_scoped_publication?.publication_state ||
      record.runScopedPublication?.publicationState
    ),
    finalJobState: cleanString(
      record.final_job_state ||
      record.finalJobState ||
      record.state ||
      record.run_scoped_publication?.final_job_state ||
      record.runScopedPublication?.finalJobState
    ),
    manifestKey: cleanString(
      record.published_result_manifest_key ||
      record.publishedResultManifestKey ||
      record.artifact_manifest_key ||
      record.artifactManifestKey
    ),
    resultManifestObjectKey: cleanString(
      record.result_manifest_object_key ||
      record.resultManifestObjectKey ||
      record.artifact_object_key ||
      record.artifactObjectKey
    ),
    resultLookupScope: cleanString(
      record.result_lookup_scope || record.resultLookupScope
    ),
    nodeList: cleanString(record.node_list || record.nodeList),
    sourcePhase: cleanString(record.source_phase || record.sourcePhase),
    retentionScope: cleanString(record.retention_scope || record.retentionScope),
    latestResultAt: latestIso(
      record.updated_at,
      record.updatedAt,
      record.completed_at,
      record.completedAt,
      record.published_at,
      record.publishedAt,
      record.publication_time,
      record.publicationTime,
      record.end_time,
      record.endTime,
      record.start_time,
      record.startTime,
      record.submitted_at,
      record.submittedAt,
      record.submit_time,
      record.submitTime,
      record.created_at,
      record.createdAt,
      record.run_scoped_publication?.updated_at,
      record.runScopedPublication?.updatedAt,
      record.run_scoped_publication?.published_at,
      record.runScopedPublication?.publishedAt,
      record.run_result_identity_receipt?.updated_at,
      record.runResultIdentityReceipt?.updatedAt,
      record.deterministic_result_binding?.updated_at,
      record.deterministicResultBinding?.updatedAt
    ),
    via: cleanString(record.via)
  };
}

function preferNonEmptyValue(current, fallback) {
  if (typeof current === "string") {
    return current.trim() ? current : fallback;
  }
  if (current !== null && current !== undefined) {
    return current;
  }
  return fallback;
}

function mergeNormalizedHpcResultRecords(primary = {}, fallback = {}) {
  const merged = {};
  const keys = new Set([...Object.keys(fallback || {}), ...Object.keys(primary || {})]);
  for (const key of keys) {
    merged[key] = preferNonEmptyValue(primary[key], fallback[key]);
  }
  return merged;
}

function compareLatestResult(left = {}, right = {}) {
  const leftTime = Date.parse(cleanString(left.latestResultAt || "")) || 0;
  const rightTime = Date.parse(cleanString(right.latestResultAt || "")) || 0;
  return rightTime - leftTime;
}

function buildLaneResultSummary(slug, workstreamId, result = {}) {
  const lookupJobId = cleanString(
    result.submittedJobId || result.jobId || result.publishedResultJobId
  );
  const resultJobId = cleanString(result.publishedResultJobId || result.jobId);
  const runLabel = cleanString(
    result.publishedResultRunLabel || result.requestedRunLabel
  );
  const profileId = cleanString(result.profileId);
  const publicationState = cleanString(result.publicationState);
  const finalJobState = cleanString(result.finalJobState);
  const manifestKey = cleanString(result.manifestKey);
  const resultManifestObjectKey = cleanString(result.resultManifestObjectKey);
  const nodeList = cleanString(result.nodeList);
  const sourcePhase = cleanString(result.sourcePhase);
  const retentionScope = cleanString(result.retentionScope);
  const resultReady = Boolean(
    manifestKey || resultManifestObjectKey || resultJobId
  );
  const stateParts = [publicationState, finalJobState].filter(Boolean);

  let signalLine = "No published result has returned yet.";
  if (runLabel && stateParts.length > 0) {
    signalLine = `Latest returned work: ${runLabel} · ${stateParts.join(" · ")}`;
  } else if (runLabel) {
    signalLine = `Latest returned work: ${runLabel}`;
  } else if (profileId && stateParts.length > 0) {
    signalLine = `Latest ${profileId} result is ${stateParts.join(" · ")}`;
  } else if (profileId) {
    signalLine = `Latest returned work came through ${profileId}`;
  } else if (stateParts.length > 0) {
    signalLine = `Latest returned work is ${stateParts.join(" · ")}`;
  }
  const qualifiers = [nodeList, sourcePhase, retentionScope].filter(Boolean);
  if (qualifiers.length > 0 && signalLine !== "No published result has returned yet.") {
    signalLine = `${signalLine} · ${qualifiers.join(" · ")}`;
  }

  let recommendedAction = resultReady
    ? "Open what came back and decide whether it deserves promotion."
    : "Keep watching this lane until the latest run resolves into a published result.";
  if (!lookupJobId) {
    recommendedAction = "Run new work in this lane so Beagle has something concrete to bring back.";
  }

  return {
    projectSlug: slug,
    workstreamId,
    lookupJobId,
    submittedJobId: cleanString(result.submittedJobId),
    publishedResultJobId: cleanString(result.publishedResultJobId),
    profileId,
    requestedRunLabel: cleanString(result.requestedRunLabel),
    publishedResultRunLabel: runLabel,
    publicationState,
    finalJobState,
    manifestKey,
    resultManifestObjectKey,
    resultLookupScope: cleanString(result.resultLookupScope),
    latestResultAt: cleanString(result.latestResultAt),
    resultReady,
    signalLine,
    recommendedAction,
    resultRoute: lookupJobId ? `/api/projects/${slug}/hpc/results/${lookupJobId}` : "",
    manifestRoute: lookupJobId
      ? `/api/projects/${slug}/hpc/results/${lookupJobId}/manifest`
      : "",
    artifactRoute: lookupJobId
      ? `/api/projects/${slug}/hpc/jobs/${lookupJobId}/artifact`
      : "",
    stdoutRoute: lookupJobId
      ? `/api/projects/${slug}/hpc/jobs/${lookupJobId}/stdout-object`
      : "",
    via: cleanString(result.via || "cockpit-darwin-hpc")
  };
}

async function buildProjectLaneResultSummary(project = {}) {
  const slug = cleanString(project?.projectSlug || project?.slug);
  const workstreamId = cleanString(
    project?.workstreamId ||
    project?.workspace?.workstreamId ||
    project?.workspaceState?.workstreamId ||
    ""
  );
  if (!slug || !workstreamId) {
    return null;
  }

  try {
    const listPayload = await listHpcResults({ workstream_id: workstreamId });
    const latest = extractHpcResultRecords(listPayload)
      .map(normalizeHpcResultRecord)
      .filter(
        (entry) =>
          cleanString(entry.jobId || entry.submittedJobId || entry.publishedResultJobId)
      )
      .sort(compareLatestResult)[0];

    if (!latest) {
      return null;
    }

    const detailLookupId = cleanString(
      latest.submittedJobId || latest.jobId || latest.publishedResultJobId
    );
    let detailed = latest;
    if (detailLookupId) {
      try {
        const detailPayload = await getHpcResult(slug, detailLookupId);
        detailed = mergeNormalizedHpcResultRecords(
          normalizeHpcResultRecord(detailPayload?.data || detailPayload),
          latest
        );
      } catch {
        detailed = latest;
      }
    }

    return buildLaneResultSummary(slug, workstreamId, detailed);
  } catch {
    return null;
  }
}

function inferClusterHealth(catalog = {}) {
  const projects = Array.isArray(catalog?.projects) ? catalog.projects : [];
  const statuses = projects
    .map(
      (entry) =>
        cleanString(entry?.operatingPosture?.cluster?.status) ||
        cleanString(entry?.missionControl?.cluster?.status) ||
        cleanString(entry?.operatingPosture?.project?.posture)
    )
    .filter(Boolean);

  if (statuses.some((status) => ["failed", "error", "critical"].includes(status))) {
    return "critical";
  }
  if (statuses.some((status) => ["degraded", "stale", "warn", "warning"].includes(status))) {
    return "degraded";
  }
  if (statuses.some((status) => ["healthy", "always-on", "live"].includes(status))) {
    return "healthy";
  }
  return "unknown";
}

function latestIso(...values) {
  const normalized = values
    .flat()
    .map((value) => cleanString(value))
    .filter(Boolean)
    .sort((left, right) => new Date(right).getTime() - new Date(left).getTime());
  return normalized[0] || "";
}

async function completeChatRequest(req, deps, options = {}) {
  const onToken = typeof options.onToken === "function" ? options.onToken : null;
  const prompt = cleanString(req.body?.prompt);
  if (!prompt) {
    throw contractFailure(ErrorCode.BAD_REQUEST, "prompt is required");
  }

  const system = cleanString(req.body?.system);
  const requiresMath =
    req.body?.requires_math === true || req.body?.requiresMath === true;
  const requiresHighQuality =
    req.body?.requires_high_quality === true || req.body?.requiresHighQuality === true;
  const offlineRequired =
    req.body?.offline_required === true || req.body?.offlineRequired === true;
  const requestedFlowState = cleanString(
    req.body?.flowState || req.body?.flow_state
  );
  const requestedPhysioPolicy = normalizePhysioPolicy(
    req.body?.physioPolicy || req.body?.physio_policy
  );
  const requestedDiscussionProfile = cleanString(
    req.body?.discussionProfile || req.body?.discussion_profile
  );
  const effectiveDiscussionProfile =
    requestedDiscussionProfile ||
    cleanString(requestedPhysioPolicy?.discussionProfile);
  // Ground the answer in the user's exocortex memory (RAG) instead of replying
  // generically. Without this, the mobile chat was a context-blind chatbot.
  // Fail-soft: fetchExocortexContext returns "" on any error/timeout.
  // (The personal-space block below further grounds in biography + physiome +
  // temporal memory, and reassigns effectiveSystem — hence `let`.)
  const userTurn = normalizeUserTurn(req.body?.user_turn || req.body?.userTurn);
  const recallQuery = userTurn?.content || prompt;
  const memoryContext = await fetchExocortexContext(recallQuery);
  const mergedSystem = [cleanString(req.body?.system), memoryContext]
    .filter(Boolean)
    .join("\n\n");
  let effectiveSystem = buildMobileChatSystem(
    mergedSystem,
    requestedFlowState,
    requestedPhysioPolicy
  );

  // Personal space: ground the companion in the user's living biography and
  // current physiome state so it responds as someone who actually knows him.
  // Both fetches are best-effort — grounding must never block or fail the chat.
  const chatSpace = cleanString(req.body?.space || req.body?.chatSpace).toLowerCase();
  let biographyDigest = "";
  let physiomeDigest = "";
  if (chatSpace === "personal") {
    // Persona first (who you are) — always present, even if grounding fails.
    // Then the grounding (what you know about him): physiome + living biography.
    const clientTime = cleanString(req.body?.clientTime);
    const tz = cleanString(req.body?.timezone) || "UTC";
    const lastContactRaw = cleanString(req.body?.lastContactAt);
    const now = clientTime && !Number.isNaN(Date.parse(clientTime)) ? new Date(clientTime) : new Date();
    const lastContactAt = lastContactRaw && !Number.isNaN(Date.parse(lastContactRaw)) ? new Date(lastContactRaw) : null;
    const ctx = buildTemporalContext({ now, timezone: tz, lastContactAt });
    // Live physio + logged affect (CORPO + AFETO) the client sends per turn.
    const agoraBody = {
      hrvMs: finiteNum(req.body?.hrv_ms),
      heartRate: finiteNum(req.body?.heart_rate),
      readiness: cleanString(req.body?.readiness),
      sleepHours: finiteNum(req.body?.sleep_hours),
      stateOfMind: finiteNum(req.body?.state_of_mind),
      stateOfMindLabel: cleanString(req.body?.state_of_mind_label),
      flowState: requestedFlowState,
    };
    // Live space weather (CÉU) the client sends — the SAME values driving the aura.
    const clientSky = {
      kp: finiteNum(req.body?.kp),
      dst: finiteNum(req.body?.dst),
      solarWind: finiteNum(req.body?.solar_wind),
      bz: finiteNum(req.body?.bz),
    };
    const sections = [PERSONAL_PERSONA, "## Trabalho central — Sounio", SOUNIO_WORK_SECTION];
    let agoraInserted = false;
    try {
      const userText = recallQuery;
      const fetchSky = typeof deps?.fetchSpaceWeatherNow === "function"
        ? deps.fetchSpaceWeatherNow
        : fetchSpaceWeatherNow;
      // Grounding context is the dominant cost of the companion turn — it becomes
      // the voice model's system prompt, and prefill of a long grounded prompt on
      // the 106B costs ~6s per ~3k tokens. So bound each piece: cap the digests and
      // inject only the few most-relevant memories. The persona + the salient
      // grounding stay; only the excess that bloats prefill is trimmed.
      const [bioResult, physioResult, memoryResults, skyFetch] = await Promise.all([
        fetchBiographyDigest(),
        fetchPhysiomeDigest(),
        fetchRecentMemories(userText, { k: 4 }),
        fetchSky()
      ]);
      // Single source of truth: prefer the client's live values; fall back per-field to
      // the server fetch (old app build or cold-start turn before SpaceWeatherStore fetched).
      const sky = {
        kp: clientSky.kp ?? (skyFetch?.kp ?? null),
        dst: clientSky.dst ?? (skyFetch?.dst ?? null),
        solarWind: clientSky.solarWind ?? (skyFetch?.solarWind ?? null),
        bz: clientSky.bz ?? (skyFetch?.bz ?? null),
      };
      const agora = formatAgora({ ctx, body: agoraBody, sky });
      if (agora) {
        sections.splice(1, 0, agora);
        agoraInserted = true;
      }
      biographyDigest = cleanString(bioResult?.digest).slice(0, 1800);
      physiomeDigest = cleanString(physioResult?.digest).slice(0, 600);
      if (physiomeDigest) {
        sections.push("## Estado físico+ambiente recente", physiomeDigest);
      }
      if (biographyDigest) {
        sections.push(
          "## Quem é Demetrios (biografia viva — fale como quem o conhece de verdade, sem genéricos)",
          biographyDigest
        );
      }
      const stamped = stampMemories(filterTrustedMemories(memoryResults), now, tz).slice(0, 4);
      if (stamped.length) {
        sections.push(
          "## O que ele já te contou (memórias — situe no tempo quando ajudar)",
          stamped.join("\n")
        );
      }
    } catch {
      // ignore — proceed ungrounded rather than break the chat
    }
    // If grounding fetches failed before `## Agora` was inserted, still give the
    // companion the instant it can know from client-sent values alone (no I/O).
    if (!agoraInserted) {
      const agora = formatAgora({ ctx, body: agoraBody, sky: clientSky });
      if (agora) sections.splice(1, 0, agora);
    }
    effectiveSystem = [...sections, effectiveSystem].filter(Boolean).join("\n\n");
  }

  let appliedDiscussionProfile = effectiveDiscussionProfile || "cluster";

  let result;
  if (chatSpace === "personal") {
    appliedDiscussionProfile = "personal-ensemble";
    result = await runMuseVoiceEnsemble({
      prompt,
      system: effectiveSystem,
      voiceModel: cleanString(req.body?.voiceModel || req.body?.voice_model)
        || cleanString(process.env.PROJECT_COCKPIT_PERSONAL_VOICE_MODEL)
        || "glm-5.1",
      onToken
    });
    // Memory spine: capture this exchange into the exocortex. Fire-and-forget — the reply
    // is already on its way to the user; ingestion must never block or fail the chat.
    ingestPersonalTurn({
      sessionId: cleanString(req.body?.session_id || req.body?.sessionId),
      userText: prompt,
      userTurn,
      assistantText: cleanString(result?.payload?.text || result?.payload?.answer || result?.payload?.response),
      clientTime: cleanString(req.body?.clientTime),
      timezone: cleanString(req.body?.timezone),
    }, { tokenFn: fetchOperatorToken }).catch(() => {});
  } else {
  const subscriptionProfile = normalizeSubscriptionDiscussionProfile(effectiveDiscussionProfile);
  const cheapProviderProfile = normalizeCheapDiscussionProfile(effectiveDiscussionProfile);
  if (subscriptionProfile) {
    appliedDiscussionProfile = subscriptionProfile;
    result = await proxySubscriptionBridgeCompletion({
      prompt,
      system: effectiveSystem,
      provider: subscriptionProfile,
      projectSlug: cleanString(req.body?.projectSlug || req.body?.project_slug),
      projectFamily: cleanString(req.body?.projectFamily || req.body?.project_family),
      publicationScope: cleanString(req.body?.publicationScope || req.body?.publication_scope),
      readCatalog: deps.readCatalog
    });
  } else if (cheapProviderProfile) {
    appliedDiscussionProfile = cheapProviderProfile;
    result = await proxyCheapProviderCompletion({
      prompt,
      system: effectiveSystem,
      provider: cheapProviderProfile
    });
  } else if (
    effectiveDiscussionProfile &&
    !["cluster", "cluster-default", "default"].includes(
      effectiveDiscussionProfile.toLowerCase()
    )
  ) {
    const catalog = await deps.readCatalog();
    const profile = findDiscussionLabProfile(catalog, effectiveDiscussionProfile);
    if (!profile) {
      if (["qwen3b", "yi6b"].includes(effectiveDiscussionProfile.toLowerCase())) {
        appliedDiscussionProfile = "cluster";
        result = await proxyBeagleCompletion({
          prompt,
          system: effectiveSystem,
          requires_math: requiresMath,
          requires_high_quality: requiresHighQuality,
          offline_required: offlineRequired
        });
      } else {
        throw contractFailure(
          ErrorCode.NOT_FOUND,
          `unknown discussion profile: ${effectiveDiscussionProfile}`
        );
      }
    } else {
      const profileStatus = cleanString(profile?.status || "").toLowerCase();
      if (profileStatus !== "available") {
        throw contractFailure(
          ErrorCode.CONFLICT,
          `discussion profile ${cleanString(profile?.id || requestedDiscussionProfile)} is ${profileStatus || "unavailable"}`
        );
      }
      appliedDiscussionProfile = cleanString(profile?.id) || effectiveDiscussionProfile;
      result = await proxyDiscussionLabCompletion({
        prompt,
        system: effectiveSystem,
        profile
      });
    }
  } else {
    appliedDiscussionProfile = "cluster";
    result = await proxyBeagleCompletion({
      prompt,
      system: effectiveSystem,
      requires_math: requiresMath,
      requires_high_quality: requiresHighQuality,
      offline_required: offlineRequired
    });
  }
  }

  if (result.status < 200 || result.status >= 300) {
    const errorMessage =
      cleanString(result.payload?.error) ||
      cleanString(result.payload?.message) ||
      "chat completion unavailable";
    throw contractFailure(mapStatusCodeToErrorCode(result.status), errorMessage);
  }

  const responseText = cleanString(
    result.payload?.text || result.payload?.answer || result.payload?.response
  );
  if (!responseText) {
    throw contractFailure(ErrorCode.INTERNAL, "empty completion response");
  }

  const provider = cleanString(result.payload?.provider || result.payload?.model || "");
  const tier = cleanString(result.payload?.tier || result.payload?.provider_tier || "");
  const model = provider || tier || "unknown";
  const generatedAt = new Date().toISOString();
  const totalTokens = Number(result.payload?.usage?.total_tokens);

  return {
    response: responseText,
    model,
    provider: provider || model,
    tier,
    source: normalizeSource(result.payload?.source) || "cluster",
    agentKind: cleanString(result.payload?.agentKind || result.payload?.agent_kind),
    sessionId: cleanString(result.payload?.sessionId || result.payload?.session_id),
    podName: cleanString(result.payload?.podName || result.payload?.pod_name),
    conversationMode:
      cleanString(result.payload?.conversationMode || result.payload?.conversation_mode)
      || cleanString(requestedPhysioPolicy?.modeLabel),
    appliedDiscussionProfile:
      cleanString(result.payload?.appliedDiscussionProfile || result.payload?.applied_discussion_profile)
      || appliedDiscussionProfile,
    flowState:
      cleanString(result.payload?.flowState || result.payload?.flow_state)
      || requestedFlowState.toUpperCase(),
    tokensUsed: Number.isFinite(totalTokens) && totalTokens > 0
      ? totalTokens
      : estimateTokenCount(prompt, effectiveSystem, responseText),
    generatedAt,
    truthMode: cleanString(result.payload?.truthMode) || "observed",
    beagleUrl: cleanString(result.payload?.beagle_url || result.beagleUrl || ""),
    grounded: Boolean(biographyDigest || physiomeDigest),
    biographyDigestPresent: Boolean(biographyDigest)
  };
}

export { completeChatRequest };

async function annotateClientSession(req, deps, projectSlug, currentAction) {
  const clientSessionId = cleanString(req.body?.clientSessionId);
  if (!clientSessionId) {
    return null;
  }

  return deps.touchSession(
    projectSlug,
    clientSessionId,
    deps.deriveViewer(req, req.body?.alias),
    {
      currentAction,
      lastMutationAt: new Date().toISOString(),
      lastMutationLabel: currentAction
    }
  );
}

export function registerMobileRoutes(app, deps) {
  app.get(
    "/api/mobile/v1/health",
    withEnvelope(async () => {
      const generatedAt = new Date().toISOString();
      return {
        data: {
          status: "ok",
          service: "project-cockpit-mobile",
          version: "v1",
          generatedAt
        },
        meta: buildMeta(generatedAt)
      };
    })
  );

  // Latest space weather for the phone (physiome is ClusterIP-only, so the app reaches
  // it through the cockpit). The same snapshot drives the mascot aura AND rides back in
  // the chat body, so prompt == screen. Best-effort: { ok, latest: null } when upstream
  // is unavailable.
  app.get("/api/mobile/v1/space-weather", async (_req, res) => {
    const fetchSky = typeof deps?.fetchSpaceWeatherNow === "function"
      ? deps.fetchSpaceWeatherNow
      : fetchSpaceWeatherNow;
    const latest = await fetchSky();
    res.json({ ok: true, latest });
  });

  // Resolve to `fallback` if `p` rejects OR exceeds `ms` — never hang, never throw.
  // The mobile summary fan-out hits live per-project services; without this, ONE slow or
  // hung downstream (sessions / lane-result) made the whole endpoint time out. `catalog`
  // stays fast because it only reads a cached file; this gives `summary` the same
  // graceful-degradation contract (return partial data instead of hanging).
  const SUMMARY_SUBCALL_TIMEOUT_MS = Number(
    process.env.PROJECT_COCKPIT_MOBILE_SUMMARY_TIMEOUT_MS || 3000
  );
  const withTimeout = (p, ms, fallback) =>
    new Promise((resolve) => {
      let done = false;
      const t = setTimeout(() => {
        if (!done) {
          done = true;
          resolve(fallback);
        }
      }, ms);
      Promise.resolve(p).then(
        (v) => {
          if (!done) {
            done = true;
            clearTimeout(t);
            resolve(v);
          }
        },
        () => {
          if (!done) {
            done = true;
            clearTimeout(t);
            resolve(fallback);
          }
        }
      );
    });

  app.get(
    "/api/mobile/v1/summary",
    withEnvelope(async () => {
      try {
        let catalog = null;
        try {
          catalog = await deps.readCachedCatalogExecutiveState({ preferStale: true });
        } catch {
          catalog = null;
        }
        const projects = Array.isArray(catalog?.projects) ? catalog.projects : [];
        const perProject = await Promise.all(
          projects.map(async (entry) => {
            const slug = cleanString(entry?.projectSlug);
            if (!slug) {
              return null;
            }
            const resolvedProject = await withTimeout(
              deps.getProjectOrThrow(slug).catch(() => entry),
              SUMMARY_SUBCALL_TIMEOUT_MS,
              entry
            );
            const laneProject = {
              projectSlug: cleanString(
                resolvedProject?.projectSlug || resolvedProject?.slug || slug
              ),
              slug,
              workstreamId: cleanString(
                resolvedProject?.workstreamId ||
                resolvedProject?.workspace?.workstreamId ||
                resolvedProject?.workspaceState?.workstreamId ||
                entry?.workstreamId ||
                entry?.workspace?.workstreamId
              )
            };
            const [clientSessions, agentSessions, laneResult] = await Promise.all([
              withTimeout(deps.listProjectSessions(slug), SUMMARY_SUBCALL_TIMEOUT_MS, { active: [] }),
              withTimeout(listAgentSessions(slug).catch(() => []), SUMMARY_SUBCALL_TIMEOUT_MS, []),
              withTimeout(buildProjectLaneResultSummary(laneProject), SUMMARY_SUBCALL_TIMEOUT_MS, null)
            ]);
            const activeClientSessions = Array.isArray(clientSessions?.active)
              ? clientSessions.active.map(normalizeClientSession)
              : [];
            const activeAgentSessions = (Array.isArray(agentSessions) ? agentSessions : []).filter(
              (session) => Boolean(session?.name)
            );
            return {
              slug,
              activeClientSessions,
              activeAgentSessions,
              laneResult
            };
          })
        );
        const filtered = perProject.filter(Boolean);
        const generatedAt = cleanString(catalog?.generatedAt) || new Date().toISOString();
        return {
          data: {
            generatedAt,
            activeAgentsCount: filtered.reduce(
              (sum, entry) => sum + entry.activeAgentSessions.length,
              0
            ),
            activeSessionsCount: filtered.reduce(
              (sum, entry) => sum + entry.activeClientSessions.length,
              0
            ),
            clusterHealth: inferClusterHealth(catalog || {}),
            lastMemorySyncTime: latestIso(
              filtered.map((entry) =>
                entry.activeClientSessions.map((session) => session.lastMemorySyncAt)
              )
            ),
            laneResults: filtered
              .map((entry) => entry.laneResult)
              .filter(Boolean)
          },
          meta: buildMeta(generatedAt, catalog)
        };
      } catch (error) {
        rethrowAsContract(error, "summary unavailable");
      }
    })
  );

  app.get(
    "/api/mobile/v1/catalog",
    withEnvelope(async () => {
      try {
        let catalog = null;
        try {
          catalog = await deps.readCachedCatalogExecutiveState({ preferStale: true });
        } catch {
          catalog = null;
        }
        const generatedAt = cleanString(catalog?.generatedAt) || new Date().toISOString();
        return {
          data: {
            generatedAt,
            projectPosturePolicy: catalog?.projectPosturePolicy || null,
            projects: Array.isArray(catalog?.projects)
              ? catalog.projects.map(normalizeCatalogProject)
              : []
          },
          meta: buildMeta(generatedAt, catalog)
        };
      } catch (error) {
        rethrowAsContract(error, "catalog unavailable");
      }
    })
  );

  app.get(
    "/api/mobile/v1/projects/:slug/overview",
    withEnvelope(async (req) => {
      try {
        const project = await deps.getProjectOrThrow(req.params.slug);
        const depth = req.query.depth === "deep" ? "deep" : "fast";
        const [mission, lane, research, inference, viewer, goWorkNow] = await Promise.all([
          deps.buildMissionControlResponse(project, depth),
          deps.buildClusterLaneTruthResponse(project, depth),
          deps.buildResearchOperationsResponse(project, depth),
          deps.buildInferenceRuntimeResponse(project),
          deps.buildViewerRuntimeResponse(project),
          deps.buildGoWorkNowResponse(project, depth)
        ]);

        const generatedAt =
          cleanString(mission?.generatedAt) ||
          cleanString(goWorkNow?.generatedAt) ||
          new Date().toISOString();
        const goWorkNowPacket = goWorkNow?.goWorkNow || {};
        const operatingPosture = goWorkNow?.operatingPosture || null;
        const laneProject = {
          projectSlug: cleanString(project?.projectSlug || project?.slug || req.params.slug),
          slug: cleanString(project?.projectSlug || project?.slug || req.params.slug),
          workstreamId: cleanString(
            project?.workstreamId ||
            project?.workspace?.workstreamId ||
            goWorkNowPacket?.workspaceState?.workstreamId ||
            goWorkNowPacket?.workspace?.workstreamId
          )
        };
        const laneResult = await buildProjectLaneResultSummary(laneProject);

        return {
          data: {
            project: normalizeProject(project),
            depth,
            missionControl: mission?.missionControl || {},
            clusterLaneTruth: lane?.clusterLaneTruth || {},
            researchOperations: research?.researchOperations || {},
            inferenceRuntime: inference?.runtime || {},
            viewerRuntime: {
              renderer: viewer?.renderer || {},
              runtimeCapabilities: viewer?.runtimeCapabilities || null
            },
            operatingPosture,
            workspaceState: goWorkNowPacket?.workspaceState || null,
            latestObservedOperation: goWorkNowPacket?.latestObservedOperation || null,
            laneResult,
            actions: normalizeActionList(project, goWorkNowPacket, operatingPosture),
            generatedAt
          },
          meta: buildMeta(
            generatedAt,
            mission,
            lane,
            research,
            inference?.runtime,
            viewer?.renderer
          )
        };
      } catch (error) {
        rethrowAsContract(error, "project overview unavailable");
      }
    })
  );

  app.get(
    "/api/mobile/v1/projects/:slug/actions",
    withEnvelope(async (req) => {
      try {
        const project = await deps.getProjectOrThrow(req.params.slug);
        const depth = req.query.depth === "deep" ? "deep" : "fast";
        const goWorkNow = await deps.buildGoWorkNowResponse(project, depth);
        const generatedAt = cleanString(goWorkNow?.generatedAt) || new Date().toISOString();
        const packet = goWorkNow?.goWorkNow || {};
        const operatingPosture = goWorkNow?.operatingPosture || null;

        return {
          data: {
            project: normalizeProject(project),
            operatingPosture,
            workspaceState: packet.workspaceState || null,
            latestObservedOperation: packet.latestObservedOperation || null,
            actions: normalizeActionList(project, packet, operatingPosture),
            generatedAt
          },
          meta: buildMeta(generatedAt, goWorkNow)
        };
      } catch (error) {
        rethrowAsContract(error, "project actions unavailable");
      }
    })
  );

  app.post(
    "/api/mobile/v1/projects/:slug/actions/:actionId",
    acceptBodyIdempotencyKey,
    idempotent(),
    withEnvelope(async (req) => {
      try {
        requireConfirmed(req, "mobile action");
        const project = await deps.getProjectOrThrow(req.params.slug);
        const actionId = cleanString(req.params.actionId);
        const { label, output } = await deps.runGoWorkNowAction(project, actionId);
        await annotateClientSession(
          req,
          deps,
          project.projectSlug,
          `mobile-action:${label || actionId}`
        );

        const refreshed = await deps.buildGoWorkNowResponse(project, "fast");
        const generatedAt = cleanString(refreshed?.generatedAt) || new Date().toISOString();
        const packet = refreshed?.goWorkNow || {};
        const operatingPosture = refreshed?.operatingPosture || null;

        return {
          data: {
            project: normalizeProject(project),
            action: {
              id: actionId,
              label: label || actionId,
              status: "completed",
              output: cleanString(output)
            },
            operatingPosture,
            workspaceState: packet.workspaceState || null,
            actions: normalizeActionList(project, packet, operatingPosture),
            generatedAt
          },
          meta: buildMeta(generatedAt, refreshed)
        };
      } catch (error) {
        rethrowAsContract(error, "mobile action failed");
      }
    })
  );

  app.post(
    "/api/mobile/v1/projects/:slug/ideas",
    acceptBodyIdempotencyKey,
    idempotent(),
    withEnvelope(async (req) => {
      try {
        const project = await deps.getProjectOrThrow(req.params.slug);
        const projectFamily = deriveProjectFamily(
          project.projectSlug,
          req.body?.project_family || req.body?.projectFamily
        );
        const publicationScope = derivePublicationScope(
          projectFamily,
          req.body?.publication_scope || req.body?.publicationScope
        );
        const entry = buildScratchpadEntry(project.projectSlug, {
          text: req.body?.text,
          author: req.body?.author || req.body?.source || "ios",
          tags: Array.isArray(req.body?.tags)
            ? [...req.body.tags, "mobile-idea"].slice(0, 8)
            : ["mobile-idea"],
          project_family: projectFamily,
          publication_scope: publicationScope,
          promotion_state: "synced",
          consciousness_state: req.body?.consciousness_state || req.body?.consciousnessState
        });
        appendScratchpadEntry(project.projectSlug, entry);
        await annotateClientSession(req, deps, project.projectSlug, "mobile-idea:saved");
        const syncState = "synced";
        const generatedAt = new Date().toISOString();
        if (cleanString(req.body?.clientSessionId)) {
          await deps.touchSession(
            project.projectSlug,
            cleanString(req.body.clientSessionId),
            deps.deriveViewer(req, req.body?.alias),
            {
              currentAction: "mobile-idea:saved",
              lastMutationAt: generatedAt,
              lastMutationLabel: `idea:${entry.entry_id}`,
              lastMemorySyncAt: generatedAt,
              lastMemorySyncState: syncState,
              projectFamily,
              publicationScope,
              promotionState: syncState,
              workspaceTarget: `${project.projectSlug}-${projectFamily}`,
              notes: entry.text
            }
          );
        }
        return {
          data: {
            project: normalizeProject(project),
            idea: entry,
            projectFamily,
            publicationScope,
            syncState,
            generatedAt
          },
          meta: buildMeta(generatedAt)
        };
      } catch (error) {
        rethrowAsContract(error, "save idea failed");
      }
    })
  );

  app.post(
    "/api/mobile/v1/projects/:slug/delegations",
    acceptBodyIdempotencyKey,
    idempotent(),
    withEnvelope(async (req) => {
      try {
        const project = await deps.getProjectOrThrow(req.params.slug);
        const kind = cleanString(req.body?.agentKind || req.body?.kind) || "claude-code";
        const projectFamily = deriveProjectFamily(
          project.projectSlug,
          req.body?.project_family || req.body?.projectFamily
        );
        const publicationScope = derivePublicationScope(
          projectFamily,
          req.body?.publication_scope || req.body?.publicationScope
        );
        const session = await startAgentSession(project.projectSlug, kind);
        const normalized = normalizeSession(session);
        const generatedAt = new Date().toISOString();
        if (cleanString(req.body?.clientSessionId)) {
          await deps.touchSession(
            project.projectSlug,
            cleanString(req.body.clientSessionId),
            deps.deriveViewer(req, req.body?.alias),
            {
              currentAction: `mobile-delegation:${kind}`,
              lastMutationAt: generatedAt,
              lastMutationLabel: `delegated:${kind}`,
              lastDelegationAt: generatedAt,
              lastDelegationState: "delegated",
              lastDelegationAgentKind: kind,
              lastDelegationSessionId: normalized.name,
              lastDelegationPodName: normalized.podName,
              projectFamily,
              publicationScope,
              promotionState: "delegated",
              workspaceTarget: `${project.projectSlug}-${projectFamily}`
            }
          );
        }
        return {
          data: {
            project: normalizeProject(project),
            projectFamily,
            publicationScope,
            agentKind: kind,
            sessionId: normalized.name,
            podName: normalized.podName,
            resultingState: "delegated",
            session: normalized,
            generatedAt
          },
          meta: buildMeta(generatedAt)
        };
      } catch (error) {
        rethrowAsContract(error, "delegate failed");
      }
    })
  );

  app.post(
    "/api/mobile/v1/projects/:slug/heartbeat",
    withEnvelope(async (req) => {
      try {
        const project = await deps.getProjectOrThrow(req.params.slug);
        const clientSessionId = cleanString(req.body?.clientSessionId);
        if (!clientSessionId) {
          throw contractFailure(
            ErrorCode.BAD_REQUEST,
            "clientSessionId is required"
          );
        }

        const viewer = deps.deriveViewer(req, req.body?.alias);
        const projectFamily = deriveProjectFamily(
          project.projectSlug,
          req.body?.project_family || req.body?.projectFamily
        );
        const publicationScope = derivePublicationScope(
          projectFamily,
          req.body?.publication_scope || req.body?.publicationScope
        );
        const session = await deps.touchSession(project.projectSlug, clientSessionId, viewer, {
          route:
            cleanString(req.body?.route) ||
            `/api/mobile/v1/projects/${project.projectSlug}/overview`,
          currentAction:
            cleanString(req.body?.currentAction) || "using-mobile-cockpit",
          projectFamily,
          publicationScope,
          workspaceTarget: `${project.projectSlug}-${projectFamily}`
        });
        const sessions = await deps.listProjectSessions(project.projectSlug);
        const generatedAt = new Date().toISOString();

        return {
          data: {
            project: normalizeProject(project),
            viewer,
            session: normalizeClientSession(session),
            sessions: {
              active: (Array.isArray(sessions?.active) ? sessions.active : []).map(
                normalizeClientSession
              ),
              recent: (Array.isArray(sessions?.recent) ? sessions.recent : []).map(
                normalizeClientSession
              )
            },
            generatedAt
          },
          meta: buildMeta(generatedAt)
        };
      } catch (error) {
        rethrowAsContract(error, "mobile heartbeat failed");
      }
    })
  );

  app.get(
    "/api/mobile/v1/projects/:slug/agent-sessions",
    withEnvelope(async (req) => {
      try {
        await deps.getProjectOrThrow(req.params.slug);
        const sessions = await listAgentSessions(req.params.slug);
        const generatedAt = new Date().toISOString();
        return {
          data: {
            projectSlug: req.params.slug,
            sessions: sessions.map(normalizeSession),
            generatedAt
          },
          meta: buildMeta(generatedAt)
        };
      } catch (error) {
        rethrowAsContract(error, "agent session list unavailable");
      }
    })
  );

  app.get(
    "/api/mobile/v1/projects/:slug/agent-sessions/:kind",
    withEnvelope(async (req) => {
      try {
        await deps.getProjectOrThrow(req.params.slug);
        const session = await getAgentSession(req.params.slug, req.params.kind);
        const generatedAt = new Date().toISOString();
        return {
          data: {
            projectSlug: req.params.slug,
            session: normalizeSession(session),
            generatedAt
          },
          meta: buildMeta(generatedAt)
        };
      } catch (error) {
        rethrowAsContract(error, "agent session unavailable");
      }
    })
  );

  app.post(
    "/api/mobile/v1/projects/:slug/agent-sessions",
    acceptBodyIdempotencyKey,
    idempotent(),
    withEnvelope(async (req) => {
      try {
        await deps.getProjectOrThrow(req.params.slug);
        const kind = cleanString(req.body?.kind) || "claude-code";
        const session = await startAgentSession(req.params.slug, kind);
        await annotateClientSession(
          req,
          deps,
          req.params.slug,
          `mobile-agent-session:start:${kind}`
        );
        const generatedAt = new Date().toISOString();
        return {
          data: {
            projectSlug: req.params.slug,
            action: "start",
            session: normalizeSession(session),
            generatedAt
          },
          meta: buildMeta(generatedAt)
        };
      } catch (error) {
        rethrowAsContract(error, "agent session start failed");
      }
    })
  );

  app.post(
    "/api/mobile/v1/projects/:slug/agent-sessions/:kind/pause",
    acceptBodyIdempotencyKey,
    idempotent(),
    withEnvelope(async (req) => {
      try {
        await deps.getProjectOrThrow(req.params.slug);
        const session = await pauseAgentSession(req.params.slug, req.params.kind);
        await annotateClientSession(
          req,
          deps,
          req.params.slug,
          `mobile-agent-session:pause:${req.params.kind}`
        );
        const generatedAt = new Date().toISOString();
        return {
          data: {
            projectSlug: req.params.slug,
            action: "pause",
            session: normalizeSession(session),
            generatedAt
          },
          meta: buildMeta(generatedAt)
        };
      } catch (error) {
        rethrowAsContract(error, "agent session pause failed");
      }
    })
  );

  app.post(
    "/api/mobile/v1/projects/:slug/agent-sessions/:kind/resume",
    acceptBodyIdempotencyKey,
    idempotent(),
    withEnvelope(async (req) => {
      try {
        await deps.getProjectOrThrow(req.params.slug);
        const session = await resumeAgentSession(req.params.slug, req.params.kind);
        await annotateClientSession(
          req,
          deps,
          req.params.slug,
          `mobile-agent-session:resume:${req.params.kind}`
        );
        const generatedAt = new Date().toISOString();
        return {
          data: {
            projectSlug: req.params.slug,
            action: "resume",
            session: normalizeSession(session),
            generatedAt
          },
          meta: buildMeta(generatedAt)
        };
      } catch (error) {
        rethrowAsContract(error, "agent session resume failed");
      }
    })
  );

  app.delete(
    "/api/mobile/v1/projects/:slug/agent-sessions/:kind",
    acceptBodyIdempotencyKey,
    idempotent(),
    withEnvelope(async (req) => {
      try {
        requireConfirmed(req, "agent session delete");
        await deps.getProjectOrThrow(req.params.slug);
        const session = await stopAgentSession(req.params.slug, req.params.kind, {
          deletePVC: req.body?.deletePersistentState === true
        });
        await annotateClientSession(
          req,
          deps,
          req.params.slug,
          `mobile-agent-session:stop:${req.params.kind}`
        );
        const generatedAt = new Date().toISOString();
        return {
          data: {
            projectSlug: req.params.slug,
            action: "stop",
            session: normalizeSession(session),
            generatedAt
          },
          meta: buildMeta(generatedAt)
        };
      } catch (error) {
        rethrowAsContract(error, "agent session stop failed");
      }
    })
  );

  // Offline outbox flush: the iOS app drains its locally-queued offline turns here once
  // connectivity returns. Reuses the same ingestPersonalTurn as the online chat path
  // (verbatim + sovereign distill); idempotent server-side via content_hash.
  app.post(
    "/api/mobile/v1/ingest",
    withEnvelope(async (req) => {
      const out = await handleIngestRequest(req.body || {}, { tokenFn: fetchOperatorToken });
      return out.body;
    })
  );

  app.post(
    "/api/mobile/v1/chat",
    withEnvelope(async (req) => {
      try {
        const completion = await completeChatRequest(req, deps);
        return {
          data: {
            response: completion.response,
            model: completion.model,
            source: completion.source,
            agentKind: completion.agentKind || null,
            sessionId: completion.sessionId || null,
            podName: completion.podName || null,
            conversation_mode: completion.conversationMode || null,
            applied_discussion_profile: completion.appliedDiscussionProfile || null,
            flow_state: completion.flowState || null,
            tokens_used: completion.tokensUsed,
            grounded: completion.grounded === true
          },
          meta: buildMeta(completion.generatedAt, {
            truthMode: completion.truthMode
          })
        };
      } catch (error) {
        rethrowAsContract(error, "mobile chat failed");
      }
    })
  );

  app.post("/api/mobile/v1/chat/stream", async (req, res) => {
    res.setHeader("Content-Type", "text/event-stream; charset=utf-8");
    res.setHeader("Cache-Control", "no-cache, no-transform");
    res.setHeader("Connection", "keep-alive");
    res.flushHeaders?.();

    const writeEvent = (payload) => {
      res.write(`data: ${JSON.stringify(payload)}\n\n`);
    };

    try {
      const completion = await completeChatRequest(req, deps, {
        onToken(token) {
          writeEvent({ token });
        }
      });
      writeEvent({
        done: true,
        grounded: completion.grounded === true,
        model: completion.model,
        source: completion.source,
        applied_discussion_profile: completion.appliedDiscussionProfile || null
      });
      res.end();
    } catch (error) {
      const mapped = mapStatusCodeToErrorCode(error?.statusCode);
      const code = error?.code && ErrorCode[error.code] ? error.code : mapped.code;
      writeEvent({
        done: true,
        error: error?.message || "mobile chat stream failed",
        code
      });
      res.end();
    }
  });

  app.post("/api/llm/complete", async (req, res) => {
    try {
      const completion = await completeChatRequest(req, deps);
      res.json({
        text: completion.response,
        response: completion.response,
        provider: completion.provider,
        tier: completion.tier,
        source: completion.source,
        agentKind: completion.agentKind || null,
        sessionId: completion.sessionId || null,
        podName: completion.podName || null,
        conversation_mode: completion.conversationMode || null,
        applied_discussion_profile: completion.appliedDiscussionProfile || null,
        flow_state: completion.flowState || null,
        tokens_used: completion.tokensUsed,
        truthMode: completion.truthMode
      });
    } catch (error) {
      const mapped = mapStatusCodeToErrorCode(error?.statusCode);
      const code = error?.code && ErrorCode[error.code] ? error.code : mapped.code;
      const status = ErrorCode[code]?.http || 500;
      res.status(status).json({
        error: error?.message || "chat completion failed",
        truthMode: "stale"
      });
    }
  });
}

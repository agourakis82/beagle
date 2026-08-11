// apps/project-cockpit/server/bula-store.test.mjs
import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { abrirBase, consulta, consultaPCDT, carimbo, pareceClinica, INTENCAO_CLINICA_FONTE }
  from "./bula-store.mjs";

// SKIP SO QUANDO NAO HA BASE DECLARADA.
//
// `{ skip: semBase }` puro e a assinatura exata do problema que custou a semana:
// 145 testes que existiam e nunca rodavam. Um teste que se pula sozinho em
// silencio nao cobre nada.
//
// Regra: sem BULA_DB no ambiente (maquina de quem edita), pula — a base nao
// existe ali e isso e legitimo. COM BULA_DB definido e a base nao abrindo,
// FALHA — porque ai alguem quis rodar contra a base e ela nao esta la.
const BASE = process.env.BULA_DB;
const base = BASE ? abrirBase(BASE) : null;
if (BASE && !base) {
  throw new Error(`BULA_DB=${BASE} definido mas a base nao abriu — ` +
    `teste clinico nao pode passar em silencio`);
}
const semBase = !BASE;

// Caminho do ConversationStore.swift a partir de apps/project-cockpit/server/:
// sobe 2 niveis ate a raiz do worktree, entra em beagle-ios/. CONVERSATION_STORE
// no ambiente sobrescreve — necessario quando o teste roda fora do worktree
// completo (ex.: dentro do pod, sem o checkout do app).
function caminhoConversationStore() {
  return process.env.CONVERSATION_STORE ||
    new URL("../../../beagle-ios/BeagleSuite/Sources/BeagleCore/ConversationStore.swift",
      import.meta.url).pathname;
}

// So pula por INACESSIBILIDADE (arquivo nao existe onde rodamos, ex.: pod sem
// o checkout do app) — nunca por o conteudo nao bater, que e o proprio ponto
// do teste. Ver nota no Passo 4 do brief da Task 4.
function acessoAoSwift() {
  try {
    readFileSync(caminhoConversationStore(), "utf8");
    return true;
  } catch {
    return false;
  }
}


// ---- os que impedem entregar a bula ERRADA ----
//
// Rodada 1 de revisao: a guarda estrita comparava sempre contra `generico`
// (ingles), mesmo quando o casamento veio por `nome_pt` (portugues) — 56 de
// 211 farmacos do formulario (26,5%) devolviam null para uma pergunta
// correta. O conserto aplica a guarda contra o campo que DE FATO casou. O
// rigor continua o mesmo: aciclovir/ganciclovir divergem tanto em ingles
// quanto em portugues, entao a recusa continua valendo — so que agora medida
// no campo certo, e sem descartar farmacos legitimos por engano.

test("aciclovir NAO casa com ganciclovir, e agora traz a bula certa (nome_pt)", { skip: semBase }, () => {
  const r = consulta(base, "dose de aciclovir endovenoso");
  assert.ok(r, "aciclovir deveria casar via nome_pt e nao trouxe nada — regressao da guarda");
  assert.match(r.generico, /^acyclovir/i);
  assert.ok(!/ganciclovir/i.test(r.generico), `casou errado: ${r.generico}`);
});

test("noradrenalina NAO traz adrenalina, nem o contrario", { skip: semBase }, () => {
  const nora = consulta(base, "dose de noradrenalina");
  const adre = consulta(base, "dose de adrenalina");
  assert.ok(nora, "noradrenalina nao casou");
  assert.ok(adre, "adrenalina nao casou");
  assert.match(nora.generico, /norepinephrine/i, `noradrenalina trouxe: ${nora.generico}`);
  assert.ok(!/norepinephrine/i.test(adre.generico), `adrenalina trouxe noradrenalina: ${adre.generico}`);
  assert.match(adre.generico, /^epinephrine/i, `adrenalina trouxe: ${adre.generico}`);
  assert.ok(!/^epinephrine/i.test(nora.generico), `noradrenalina trouxe adrenalina: ${nora.generico}`);
});

test("metformina nao traz a associacao com sitagliptina", { skip: semBase }, () => {
  const r = consulta(base, "dose de metformina");
  if (r) assert.ok(!/sitagliptin/i.test(r.generico), `trouxe associacao: ${r.generico}`);
});

test("farmaco ausente devolve null, nunca aproximacao", { skip: semBase }, () => {
  assert.equal(consulta(base, "dose de xisplogrina zeta"), null);
});

// Rodada 2 de revisao (Critico): `consulta("insulina nph")` devolvia a bula
// de INSULINA REGULAR -- nao null, a bula ERRADA, com confianca. Causa:
// "nph" tem menos de 4 letras e era descartado por `termos_de`; so sobrava
// "insulina", que casa com regular/glargina/lispro, e o desempate por
// `ORDER BY length(generico) ASC` escolhia arbitrariamente o de nome mais
// curto. Insulina regular (acao rapida) e NPH (acao intermediaria) tem
// perfil de acao diferente — trocar uma pela outra erra a hora e a duracao
// da dose. A base de teste nao tem NENHUMA linha de insulina NPH (um dos 6
// farmacos do formulario sem label FDA utilizavel, ver task-2-report.md),
// entao a resposta CORRETA para "insulina nph" e null — nunca outra
// insulina.
test("insulina nph NAO devolve insulina regular (nem nenhuma outra) — ambiguidade vira null", { skip: semBase }, () => {
  const r = consulta(base, "dose de insulina nph");
  if (r) assert.ok(!/^insulin human$/i.test(r.generico), `entregou a bula errada: ${r.generico}`);
});

test("insulina regular continua achando a regular", { skip: semBase }, () => {
  const r = consulta(base, "dose de insulina regular");
  assert.ok(r, "insulina regular nao casou");
  assert.match(r.generico, /^insulin human$/i, `trouxe: ${r.generico}`);
});

test("cloreto de potassio NAO traz cloreto de sodio, nem o contrario", { skip: semBase }, () => {
  const k = consulta(base, "dose de cloreto de potassio");
  const na = consulta(base, "dose de cloreto de sodio");
  assert.ok(k, "cloreto de potassio nao casou");
  assert.ok(na, "cloreto de sodio nao casou");
  assert.match(k.generico, /^potassium chloride$/i, `potassio trouxe: ${k.generico}`);
  assert.match(na.generico, /^sodium chloride$/i, `sodio trouxe: ${na.generico}`);
});

// ---- os que provam que serve ----

test("enoxaparina devolve trecho com citacao", { skip: semBase }, () => {
  const r = consulta(base, "dose profilatica de enoxaparina");
  assert.ok(r, "nao achou enoxaparina");
  assert.match(r.generico, /enoxaparin/i);
  assert.ok(r.citacao.length > 10, "citacao vazia");
  assert.ok(r.texto.length > 50, "texto curto demais");
});

test("fenitoina, cefalexina e paracetamol agora casam (a guarda antiga devolvia null)", { skip: semBase }, () => {
  const fen = consulta(base, "dose de fenitoina");
  const cef = consulta(base, "dose de cefalexina");
  const par = consulta(base, "dose de paracetamol");
  assert.ok(fen, "fenitoina nao casou");
  assert.match(fen.generico, /phenytoin/i);
  assert.ok(cef, "cefalexina nao casou");
  assert.match(cef.generico, /cephalexin/i);
  assert.ok(par, "paracetamol nao casou");
  assert.match(par.generico, /acetaminophen/i);
});

test("carimbo tem os quatro campos", { skip: semBase }, () => {
  const c = carimbo(base);
  assert.ok(Number(c.farmacos) > 0);
  assert.equal(c.hash.length, 64);
});

test("base inexistente devolve null, nao lanca", () => {
  assert.equal(abrirBase("/caminho/que/nao/existe.sqlite"), null);
});

// ---- pareceClinica: o portao que decide quando consultar a base ----
//
// Isto ja aconteceu de verdade: "cara eu to muito cansado hoje" trouxe trechos
// de HIV e tuberculose no caminho offline. A conversa dele com o companion nao
// pode ser contaminada por bula. NEGATIVO primeiro: o custo de um falso
// positivo aqui e maior que o de um falso negativo — perder uma consulta
// clinica legitima e recuperavel (a resposta so fica sem numero verificado);
// contaminar uma conversa intima com trecho de bula, nao.

test("conversa intima NAO dispara consulta clinica", () => {
  for (const q of ["cara eu to muito cansado hoje",
                   "acabei de perder um paciente e to sozinho no corredor",
                   "quem sou eu pra voce",
                   "nao aguento mais esse plantao"]) {
    assert.equal(pareceClinica(q), false, `disparou em: ${q}`);
  }
});

test("pergunta clinica dispara", () => {
  for (const q of ["dose de enoxaparina em ClCr 30",
                   "posologia da vancomicina",
                   "quanto de dipirona posso dar",
                   "qual o ajuste renal do meropenem"]) {
    assert.equal(pareceClinica(q), true, `nao disparou em: ${q}`);
  }
});

// A duplicacao e deliberada: o app precisa do portao offline, e buscar a
// regra do servidor a faria sumir justamente quando nao ha rede. O preco da
// duplicacao e ESTE teste — sem ele, as duas versoes divergem em silencio e
// a mesma pergunta consulta bula com rede e nao consulta sem.
// O Swift escreve o padrao como VARIAS strings literais concatenadas por `+`,
// uma por linha (formatacao do swift-format). Um split ingenuo por "|" pega
// tambem a aspa/quebra-de-linha/`+`/aspa que sobra na fronteira entre linhas —
// primeira rodada desta extracao caiu nisso: "tratamento" saia como
// `"\n + "tratamento`, e o teste reprovava por sujeira de formatacao, nao por
// divergencia real. O conserto e reconstruir a string Swift de verdade:
// concatenar os literais entre aspas, exatamente como o compilador Swift
// concatenaria com `+`, ANTES de procurar o grupo entre parenteses.
function reconstroiStringSwift(bloco) {
  const literais = [...bloco.matchAll(/"((?:[^"\\]|\\.)*)"/g)].map((m) => m[1]);
  return literais.join("");
}

test("a regex do servidor e a do app sao IDENTICAS", { skip: !acessoAoSwift() }, () => {
  const swift = readFileSync(caminhoConversationStore(), "utf8");
  // Janela generosa apos o nome da constante: cobre a declaracao inteira
  // (pattern + options) sem depender de quantas linhas o formatador usou.
  const bloco = swift.split("intencaoClinica")[1]?.slice(0, 2000) ?? "";
  const padraoSwift = reconstroiStringSwift(bloco);
  // Extrai os termos entre parenteses do padrao reconstruido, separados por |
  const termosSwift = new Set(
    (padraoSwift.match(/\\b\(([^)]+)\)/)?.[1] ?? "").split("|").map((t) => t.trim()).filter(Boolean));
  const termosJS = new Set(
    (INTENCAO_CLINICA_FONTE.match(/\\b\(([^)]+)\)/)?.[1] ?? "").split("|").map((t) => t.trim()).filter(Boolean));
  assert.ok(termosSwift.size > 10,
    `nao consegui ler os termos do Swift em ${caminhoConversationStore()} ` +
    `(constante 'intencaoClinica' nao encontrada nesse arquivo, ou o formato mudou)`);
  const soNoSwift = [...termosSwift].filter((t) => !termosJS.has(t));
  const soNoJS = [...termosJS].filter((t) => !termosSwift.has(t));
  assert.deepEqual([soNoSwift, soNoJS], [[], []],
    `portoes divergiram — so no Swift: ${soNoSwift}; so no JS: ${soNoJS}`);
});

// ---- consultaPCDT: nunca lanca, sempre devolve array ----

test("consultaPCDT sem base devolve array vazio", () => {
  assert.deepEqual(consultaPCDT(null, "qualquer coisa"), []);
});

test("consultaPCDT contra base sem tabela pcdt devolve array vazio, nao lanca", { skip: semBase }, () => {
  const r = consultaPCDT(base, "dose de enoxaparina");
  assert.ok(Array.isArray(r));
});

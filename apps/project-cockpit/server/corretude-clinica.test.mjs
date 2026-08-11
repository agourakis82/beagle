// apps/project-cockpit/server/corretude-clinica.test.mjs
//
// O PORTAO que faltava. Rodada 2 desta task achou (por um harness de uso
// unico, escrito so pra medir) que 10 de 211 farmacos do formulario
// recebiam a bula ERRADA com confianca -- nao null, ERRADA. A varredura que
// as rodadas 1 e 2 rodavam ate aqui so contava null vs nao-null: "achou
// alguma coisa" contava como sucesso, entao as 10 respostas erradas
// passavam por baixo dela, contadas como "ok". Essa cegueira e a doenca que
// este projeto inteiro tenta curar, um nivel acima: uma medicao que existe,
// roda, da numero -- e e cega justamente para a falha que mais importa.
//
// Este arquivo faz a varredura por CORRETUDE (nao so por null) e vira teste
// PERMANENTE: roda toda vez que a suite roda, nao so quando alguem lembra
// de medir.
import test from "node:test";
import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { fileURLToPath } from "node:url";
import { dirname, join } from "node:path";
import { abrirBase, consulta } from "./bula-store.mjs";

// Mesma convencao dos outros testes clinicos (bula-store.test.mjs): sem
// BULA_DB no ambiente (maquina de quem edita), pula -- a base nao existe
// ali e isso e legitimo. COM BULA_DB definido e a base nao abrindo, FALHA --
// porque ai alguem quis rodar contra a base e ela nao esta la. Nunca passa
// em silencio por falta de base.
const BASE = process.env.BULA_DB;
const base = BASE ? abrirBase(BASE) : null;
if (BASE && !base) {
  throw new Error(`BULA_DB=${BASE} definido mas a base nao abriu — ` +
    `portao de corretude clinica nao pode passar em silencio`);
}
const semBase = !BASE;

// Le FORMULARIO (217 pares nome-PT/generico-esperado) do MESMO arquivo que
// build_bula.py usa para montar a base (tools/base-clinica/formulario.py).
// Nao duplicamos a lista aqui em JS -- duplicar e uma fonte a mais para
// divergir da fonte real (o mesmo principio de "mesmo numero, mesma fonte"
// que motivou os dois cortes da Task 2 lerem do mesmo dump).
const AQUI = dirname(fileURLToPath(import.meta.url));
const FORMULARIO_PY = join(AQUI, "..", "..", "..", "tools", "base-clinica", "formulario.py");

function lerFormulario() {
  const codigo = [
    "import json, importlib.util",
    `spec = importlib.util.spec_from_file_location("formulario", ${JSON.stringify(FORMULARIO_PY)})`,
    "m = importlib.util.module_from_spec(spec)",
    "spec.loader.exec_module(m)",
    "print(json.dumps(m.FORMULARIO))",
  ].join("\n");
  const saida = execFileSync("python3", ["-c", codigo], { encoding: "utf8" });
  return JSON.parse(saida);
}

test("corretude clinica: os 217 pares do formulario — CERTO / RECUSA / ERRADO", { skip: semBase }, () => {
  const formulario = lerFormulario();
  assert.ok(formulario.length > 200, `formulario.py leu poucos pares (${formulario.length}) — arquivo mudou de forma?`);

  const certos = [];
  const recusas = [];
  const errados = [];

  for (const [nomePt, genericoEsperado] of formulario) {
    const r = consulta(base, `dose de ${nomePt}`);
    if (r === null) {
      // RECUSA: null. Aceitavel -- e o lado seguro do erro. Cobre tanto
      // farmaco ausente na base (sem label FDA utilizavel) quanto ambiguidade
      // que a rodada 2 decidiu recusar em vez de adivinhar.
      recusas.push(nomePt);
    } else if (r.generico.toLowerCase() === genericoEsperado.toLowerCase()) {
      certos.push(nomePt);
    } else {
      // ERRADO: devolveu um farmaco DIFERENTE do esperado, com confianca.
      // Isto e o que nao pode existir -- foi assim que insulina NPH virou
      // insulina regular.
      errados.push({ nomePt, esperado: genericoEsperado, obtido: r.generico });
    }
  }

  // ASSERCAO 1 — ERRADO tem que ser ZERO. Sem tolerancia, sem percentual.
  // Uma bula errada e uma a mais do que o aceitavel. Quando isto falhar, a
  // mensagem lista QUAL nome-PT, o que era ESPERADO e o que VEIO -- quem for
  // consertar nao pode ser obrigado a redescobrir o que este teste ja sabe.
  assert.equal(errados.length, 0,
    `${errados.length} farmaco(s) devolveram a bula ERRADA (recusar seria seguro; ` +
    `errar nao e):\n` +
    errados.map(e => `  "${e.nomePt}": esperado="${e.esperado}" obtido="${e.obtido}"`).join("\n"));

  // ASSERCAO 2 — CERTO nao pode cair abaixo do PISO. Sem isto, alguem
  // "conserta" um ERRADO futuro fazendo tudo devolver null (a assercao 1
  // acima ficaria verde e o companion, inutil em silencio, sem nenhum teste
  // acusando). PISO = o numero que a rodada 2 desta task alcancou (206/217,
  // medido e registrado em task-3-report.md), com uma folga pequena para
  // nao quebrar por 1-2 farmacos de diferenca entre builds da base de teste
  // (o dump local pode ganhar/perder um label entre exportacoes). BAIXAR
  // ESTE NUMERO E UMA DECISAO DE PRODUTO, NAO UM AJUSTE DE CONVENIENCIA —
  // quem baixar tem que justificar no commit por que menos farmacos
  // respondendo corretamente e aceitavel.
  const PISO_CERTOS = 200; // rodada 2 mediu certos=206/217; folga de 6
  assert.ok(certos.length >= PISO_CERTOS,
    `so ${certos.length} acertos (piso e ${PISO_CERTOS}) — ` +
    `${recusas.length} recusas, ${errados.length} errados. Se um ERRADO virou ` +
    `RECUSA de proposito, ajuste o piso com justificativa no commit; se o ` +
    `numero caiu sem explicacao, isto e uma regressao de cobertura.`);
});

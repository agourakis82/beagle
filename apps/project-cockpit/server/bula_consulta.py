#!/usr/bin/env python3
"""Auxiliar de consulta a base clinica verbatim, chamado pelo bula-store.mjs.

POR QUE ISTO EXISTE EM PYTHON, E NAO EM JS: o Node 20.20.2 do pod nao tem
`node:sqlite` (so chega no Node 22), e o pod nao tem `better-sqlite3` nem o
CLI `sqlite3` instalados. O que o pod TEM e python3 com o modulo sqlite3 da
stdlib, com FTS5 funcionando com o MESMO tokenizador do app iOS
(`unicode61 remove_diacritics 2`). Por isso o bula-store.mjs faz spawn deste
script em vez de ler o sqlite direto -- ~40ms de custo, ruido diante dos 10+
segundos de uma resposta de chat, contra subir o runtime inteiro do cockpit
para Node 22 ou compilar um modulo nativo no meio do plano.

Este script NAO SABE o que e um LLM e nao conversa com ninguem: recebe
(caminho da base, operacao, argumento), devolve UM JSON no stdout e sai. Erro
vira excecao nao tratada (saida != 0) de proposito -- quem trata "base
indisponivel vira null" e o `perguntar()` do lado do bula-store.mjs, que
envolve a chamada num try/catch. Aqui, silenciar o erro so esconderia bug.

Operacoes:
  abrir     -> true (ou lanca, se a base nao abre / nao tem tabela farmaco)
  consulta  -> {nomePT, generico, citacao, texto} | null   (argumento = pergunta)
  pcdt      -> [{texto, citacao}, ...]                     (argumento = JSON {pergunta, limite})
  carimbo   -> {versaoDump, data, farmacos, hash} | null   (argumento ignorado)
"""
import json
import re
import sqlite3
import sys
import unicodedata

# Palavras que NUNCA devem virar termo de busca de farmaco -- espelha a mesma
# lista de paradas do app Swift, para o mesmo texto produzir o mesmo resultado
# dos dois lados.
PARADAS = frozenset([
    "para", "dose", "doses", "posologia", "quanto", "quantas", "de", "do", "da",
    "com", "sem", "em", "no", "na", "o", "a", "um", "uma", "paciente", "adulto",
    "renal", "hepatico", "endovenoso", "oral", "profilaxia", "tratamento",
])

# Rodada 2 da revisao: qualificadores curtos que MUDAM qual farmaco e (forma
# farmaceutica / liberacao / insulina). O filtro de 4+ caracteres de
# `termos_de` existe para descartar RUIDO ("de", "com", "mg"), nao para
# descartar o que distingue "insulina nph" de "insulina regular". Uma lista
# explicita e mais segura que so afrouxar o limite de tamanho -- afrouxar
# deixaria qualquer sigla de 2-3 letras (paciente digitou errado, por
# exemplo) virar termo de busca sem controle. Isto NAO vira anchor de busca
# (curto demais para um LIKE de prefixo ser confiavel); so entra como filtro
# de desempate em `op_consulta`, junto dos demais termos_principais.
QUALIFICADORES = frozenset([
    "nph", "nf", "xr", "sr", "la", "cr", "er", "xl", "hcl", "ir", "mr", "cd",
    # Validados contra a base de teste (211 farmacos): cada um destes so
    # aparece como palavra isolada no nome_pt de UM farmaco por grupo
    # ambiguo, entao nao ha risco de desempatar errado dentro deste dado.
    # "s" distingue cetamina (ketamine) de cetamina s (ESketamine) -- duas
    # drogas com perfil clinico bem diferente, mesma classe de risco que
    # insulina NPH/regular. "b12"/"d" distinguem as vitaminas do formulario.
    "s", "b12", "d",
    # "gi" distingue octreotida (uso geral) de octreotida gi (protocolo de
    # sangramento digestivo) -- mesmo generico, secoes de posologia
    # diferentes na base; tambem validado sem colisao.
    "gi",
])


def normalizar(texto):
    """Minusculo, sem acento, so [a-z0-9 ], espacos colapsados -- mesma
    normalizacao do bula-store.mjs, para casar exatamente as mesmas palavras
    dos dois lados."""
    s = (texto or "").lower()
    s = unicodedata.normalize("NFD", s)
    s = "".join(c for c in s if not unicodedata.combining(c))
    s = re.sub(r"[^a-z0-9 ]+", " ", s)
    return re.sub(r"\s+", " ", s).strip()


def termos_de(pergunta):
    """Termos PRINCIPAIS: 4+ caracteres, fora da lista de paradas. Usados como
    ancora de busca (LIKE de prefixo) e como filtro de desempate."""
    return [p for p in normalizar(pergunta).split(" ") if len(p) >= 4 and p not in PARADAS]


def qualificadores_de(pergunta):
    """Termos QUALIFICADORES: curtos, so os que estao na lista explicita
    acima. Nunca viram ancora sozinhos; so desempatam quando ha ambiguidade
    entre farmacos que uma ancora normal ja achou."""
    return [p for p in normalizar(pergunta).split(" ") if p in QUALIFICADORES]


def op_abrir(db):
    # So confirma que a base e clinica de verdade (tem a tabela farmaco), nao
    # so um sqlite qualquer que por acaso abriu.
    db.execute("SELECT 1 FROM farmaco LIMIT 1").fetchone()
    return True


def _candidatos(db, palavra):
    """Todas as linhas cujo generico OU nome_pt comeca por `palavra` (nao so a
    primeira, LIMIT 1 como antes) -- precisamos ver TODAS para saber se a
    ancora e ambigua. `casou_por` diz qual dos dois campos bateu o prefixo, e
    a guarda estrita e aplicada NELE (achado da rodada 1: aplicar sempre em
    `generico` descartava linhas que so casaram por `nome_pt`)."""
    linhas = db.execute(
        """SELECT f.id, f.nome_pt, f.generico, f.citacao,
                  CASE WHEN lower(f.generico) LIKE ?1 THEN 'generico'
                       ELSE 'nome_pt' END AS casou_por
             FROM farmaco f
            WHERE lower(f.generico) LIKE ?1 OR lower(f.nome_pt) LIKE ?1
            ORDER BY f.id""",
        (palavra + "%",),
    ).fetchall()
    candidatos = []
    for fid, nome_pt, generico, citacao, casou_por in linhas:
        # CASAMENTO ESTRITO, no campo que casou: similaridade solta ja fez
        # aciclovir casar com GANCICLOVIR. O rigor nao muda, so e medido no
        # campo certo (rodada 1).
        campo_casado = generico if casou_por == "generico" else nome_pt
        if normalizar(campo_casado).startswith(palavra[:4]):
            candidatos.append((fid, nome_pt, generico, citacao))
    return candidatos


def op_consulta(db, pergunta):
    # Rodada 2 da revisao (Critico): `consulta("insulina nph")` devolvia a
    # bula de INSULINA REGULAR -- nao null, a bula ERRADA, com confianca.
    # Causa: so a primeira ancora que achasse QUALQUER linha era usada, e
    # quando ela batia em varios farmacos (ex.: "insulina" bate em regular,
    # glargina E lispro), o desempate por `ORDER BY length(generico) ASC`
    # escolhia arbitrariamente o de nome mais curto -- um criterio que nao
    # tem nada a ver com qual farmaco o pedido queria. O mesmo bug existia
    # (medido) para "cloreto de potassio" -> devolvia "cloreto de sodio", e
    # para "acido"/"sulfato" (3 e 2 farmacos homonimos-parciais cada).
    #
    # Duas mudancas, pedidas pela revisao:
    # 1. Qualificadores curtos ("nph") nao sao descartados por < 4 letras --
    #    entram como termo de DESEMPATE (`qualificadores_de`), nunca como
    #    ancora sozinhos (curtos demais para um LIKE de prefixo confiavel).
    # 2. Ambiguidade vira RECUSA, nao desempate por tamanho de nome. Se uma
    #    ancora bate em mais de um farmaco, so aceitamos se os OUTROS termos
    #    da pergunta (os outros termos_principais + os qualificadores)
    #    restringem para exatamente UM candidato -- cada um deles precisa
    #    aparecer como PALAVRA INTEIRA no nome_pt do candidato (nome_pt e o
    #    campo em portugues; e onde "regular"/"glargina"/"potassio"/"nph"
    #    aparecem de fato). Se sobrar mais de um, ou nenhum, essa ancora nao
    #    resolve -- tenta a proxima ancora da pergunta; se nenhuma resolver,
    #    devolve null. "nome que nao casar com folga fica de fora" (mesmo
    #    principio de casar.py, agora tambem contra o empate arbitrario).
    principais = termos_de(pergunta)
    qualificadores = qualificadores_de(pergunta)

    for i, ancora in enumerate(principais):
        candidatos = _candidatos(db, ancora)
        if not candidatos:
            continue  # esta ancora nao achou nada -- tenta a proxima

        if len(candidatos) > 1:
            # Ambiguo: so resolve se os OUTROS termos da pergunta apontarem
            # para um unico candidato. Termos vazios (nenhum outro termo na
            # pergunta) nunca desempatam sozinhos -- ambiguidade sem mais
            # informacao fica ambigua, nao vira "o primeiro que achamos".
            outros = [t for j, t in enumerate(principais) if j != i] + qualificadores
            if outros:
                candidatos = [
                    c for c in candidatos
                    if all(re.search(rf"\b{re.escape(t)}\b", normalizar(c[1])) for t in outros)
                ]
            else:
                candidatos = []

        if len(candidatos) != 1:
            continue  # ainda ambiguo (ou zerou) -- tenta a proxima ancora, nao adivinha

        fid, nome_pt, generico, citacao = candidatos[0]
        secoes = db.execute(
            "SELECT titulo, texto FROM secao WHERE farmaco_id = ? ORDER BY id LIMIT 4",
            (fid,),
        ).fetchall()
        if not secoes:
            continue
        texto = "\n\n".join(f"{titulo}\n{corpo}" for titulo, corpo in secoes)
        return {"nomePT": nome_pt, "generico": generico, "citacao": citacao, "texto": texto}
    return None


def op_pcdt(db, argumento):
    dados = json.loads(argumento) if argumento else {}
    termos = termos_de(dados.get("pergunta", ""))
    limite = int(dados.get("limite") or 2)
    if not termos:
        return []
    try:
        linhas = db.execute(
            """SELECT p.texto, p.citacao
                 FROM pcdt_busca b
                 JOIN pcdt p ON p.id = b.pcdt_id
                WHERE pcdt_busca MATCH ?
                LIMIT ?""",
            (" OR ".join(termos), limite),
        ).fetchall()
        return [{"texto": texto, "citacao": citacao} for texto, citacao in linhas]
    except sqlite3.Error:
        # Base sem a tabela pcdt_busca (ex.: base de teste da Task 3 nao roda o
        # build_pcdt.py) e um estado legitimo, nao um erro: nao ha PCDT ali.
        return []


def op_carimbo(db):
    linhas = db.execute("SELECT chave, valor FROM carimbo").fetchall()
    m = dict(linhas)
    if not m:
        return None
    return {
        "versaoDump": m.get("versao_dump"),
        "data": m.get("data"),
        "farmacos": m.get("farmacos"),
        "hash": m.get("hash"),
    }


def main():
    caminho, operacao = sys.argv[1], sys.argv[2]
    argumento = sys.argv[3] if len(sys.argv) > 3 else ""
    # mode=ro: o auxiliar so le. Uma base aberta em RO tambem falha rapido e
    # limpo quando o caminho nao existe, em vez de criar um arquivo vazio.
    con = sqlite3.connect(f"file:{caminho}?mode=ro", uri=True)
    try:
        if operacao == "abrir":
            resultado = op_abrir(con)
        elif operacao == "consulta":
            resultado = op_consulta(con, argumento)
        elif operacao == "pcdt":
            resultado = op_pcdt(con, argumento)
        elif operacao == "carimbo":
            resultado = op_carimbo(con)
        else:
            raise ValueError(f"operacao desconhecida: {operacao}")
    finally:
        con.close()
    print(json.dumps(resultado, ensure_ascii=False))


if __name__ == "__main__":
    main()

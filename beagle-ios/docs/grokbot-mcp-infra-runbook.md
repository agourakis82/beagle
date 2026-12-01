# Runbook — Grok Bot ↔ Beagle MCP (sessão de infra)

Status: roteiro, não executado. Preparado em 2026-11-28. Os caminhos de k8s e de `beagle-mcp-server/` citados
abaixo são do repo `~/Developer/beagle-tronco` (commit aa13c8ff), não do `beagle-ios`.
Precisa de sessão própria de infra (regras em `~/CLAUDE.md`). Este roteiro vale pelo quadro
descrito abaixo: se algum fato tiver mudado, pare e reavalie antes de continuar.

## Objetivo

Fazer o Grok Bot (conector MCP customizado) autenticar no `beagle-mcp-server` com o mínimo de
privilégio, ler contexto e gravar resultados via `beagle_assisted_import_batch`. O critério de conclusão
é um disparo real do Beagle cuja síntese volta com `source_platform=grok` e `session_id=correlation_id`.

## Fatos de partida (verificados no código)

| Item | Valor | Fonte |
|---|---|---|
| Deployment | `beagle/beagle-mcp-server`, 1 réplica, porta 3000, probes `/ready` e `/health` | `k8s/beagle/mcp-server.yaml` |
| Auth | `MCP_REQUIRE_AUTH=true`, `MCP_ALLOW_LEGACY_BEARER=false`, JWT validado com issuer/JWKS/audience do Secret `beagle-mcp-oauth` | `mcp-server.yaml`, `beagle-mcp-server/src/auth.ts:49-115` |
| Auth0 API | Identifier `https://mcp.agourakis.com/mcp`, RS256, escopos `exocortex:read`, `memory:write`, `chronoself:write`, `research:run`, `agent:start` | `docs/public/beagle_connector/auth0_claude_setup.md` |
| Precedente | App Auth0 do Claude com callback `https://claude.ai/api/mcp/auth_callback` (Authorization Code + PKCE) | mesmo doc |
| Escopo por tool | Exposto em `tools/list` como `beagle/requiredScopes` | `src/index.ts:241` |
| Público | `mcp.agourakis.com` via Cloudflare | `k8s/cloudflare-mcp-public.yaml`, `terraform/mcp-public/` |
| Tailnet | Service `beagle-mcp-tailnet-http` (hostname `beagle-mcp`) só em **HTTP :80**, mesmo pod e mesma auth OAuth | `mcp-server.yaml:164-181` |
| Grok Bot | Custom connector "Remote HTTPS": Server URL, headers opcionais, OAuth Client ID/secret | docs.x.ai/grok-bot/computer-and-apps |
| Grok Bot na tailnet (já existe) | `grokbot-user-300306579` online, **sem tag**, dono `agourakis82@`; `grok-bot-vm-300306579` mesmo dono, offline desde 2026-10-24; `grok-box-3` com `tag:bots`, visto em 2026-11-28 | `tailscale status --json` do Mac, 2026-11-28 |

## Decisão recomendada

- **Rede: endpoint público `https://mcp.agourakis.com/mcp`.** O caminho pela tailnet hoje é só HTTP e o tipo de
  conector do Grok é "Remote HTTPS". Não se sabe se o tráfego do conector sai da máquina do Bot (que está na
  tailnet) ou dos servidores da xAI (que não estão); por isso o caminho público é o que funciona com certeza.
  O plugin Tailscale **já está ativo**: o nó `grokbot-user-300306579` entrou sem tag e com a sua identidade,
  então hoje ele alcança o que a ACL deixa você alcançar. Isso independe desta integração; ver o Anexo.
- **Auth: um app Auth0 dedicado ao Grok Bot**, com os escopos `exocortex:read` e `memory:write` somente. Sem
  `agent:start`, `research:run` nem `chronoself:write`. Revogar esse app não afeta o Claude.
- **Nenhuma mudança no deployment, no Secret ou nas flags do MCP.** Tudo acontece no Auth0 e no app do Grok Bot.

## Raio de alcance

- Nenhum pod reinicia e nenhum host para. O `beagle-mcp-server` e o conector do Claude não são tocados.
- A mudança que fica de pé é um app novo no Auth0 (reversível: apagar ou desabilitar o app).
- Custo: cada run do Grok consome a cota semanal; o limite é 200 runs/h por routine e 300/h no total.

## Passos

### 0. Inventário e linha de base (somente leitura)

```bash
darwin-cluster-status
kubectl -n beagle get deploy,svc,pods -l app.kubernetes.io/name=beagle-mcp-server -o wide
kubectl -n beagle get secret beagle-mcp-oauth -o jsonpath='{.data}' | jq 'keys'   # só nomes das chaves
curl -s https://mcp.agourakis.com/health | jq .
curl -s https://mcp.agourakis.com/.well-known/oauth-protected-resource/mcp | jq .
curl -s -o /dev/null -w '%{http_code}\n' -X POST https://mcp.agourakis.com/mcp   # espera 401 + WWW-Authenticate
```

A linha de base está confirmada quando: health OK, metadata com `authorization_servers` apontando para o Auth0 e
POST sem token devolvendo 401. Se qualquer um falhar, pare: o problema é outro e vem antes desta integração.

### 1. Descobrir o callback do Grok Bot

No app do Grok Bot: Connect apps → Add a custom connector → Remote HTTPS. Preencha só o nome e a URL e veja se a
tela mostra uma **redirect/callback URL**. A documentação da xAI não diz qual é, então **não invente**. Anote o
valor exato. Se a tela não mostrar nenhum, pare aqui e procure no changelog ou no suporte da xAI.

### 2. Criar o app Auth0 "Grok Bot — Beagle MCP"

- Tipo Regular Web Application (o Grok guarda o client secret), com Authorization Code + PKCE.
- Allowed Callback URLs: só o valor do passo 1.
- Refresh tokens ligados, se a política permitir, para o conector não pedir login a cada expiração.
- Em APIs → `Beagle Exocortex MCP`, autorize o app **só** com `exocortex:read` e `memory:write`.
- Confirme que o access token traz `scope` ou `permissions`, porque `auth.ts` lê os dois.

### 3. Conectar no Grok Bot

- Preencha Client ID e Client secret no conector, salve, conclua "Authenticate" no browser e confirme que ele
  aparece em **Installed**.
- No app do Beagle: Ajustes → Grok Bot → **Copiar prompt de setup**. Cole a Skill e a instrução da Routine. Crie
  a Routine "Beagle Inbox" com trigger Webhook e cole o `POST to` e a key no Beagle.

### 4. Verificação por prova

1. **Leitura:** peça no chat do Grok Bot `beagle_recall_answer` com query "o que decidimos sobre o Grok Bot?" e
   scope `beagle`. Precisa voltar uma resposta citada, não um 401 ou 403.
2. **Menor privilégio:** peça uma tool que exige `agent:start` (veja `beagle/requiredScopes` em `tools/list`).
   O esperado é `insufficient_scope`. Se funcionar, os escopos estão largos demais: volte ao passo 2.
3. **Escrita real:** em Ajustes → Grok Bot → Ping. O Beagle deve mostrar "Rotina aceitou o disparo", o run deve
   aparecer no Grok e um episódio "ping recebido" deve chegar com `source_platform=grok` e `session_id` igual ao
   `correlation_id` (`beagle-grok-…`).
4. **Ponta a ponta:** no chat do Beagle, "delega ao Grok: liste 3 prioridades da semana". Depois a síntese deve
   aparecer na Home ("Latest Grok signal").

### 5. Registro

- `sounio-note "Grok Bot conectado ao MCP via app Auth0 <client_id>, escopos exocortex:read+memory:write"`
- Atualize a entrada `beagle-grokbot-integration` em `~/.config/notion-sync-queue/pending.jsonl`, ou o card no
  Notion se houver acesso, com o resultado de cada prova.

## Reversão

- Desconecte e remova o conector no Grok Bot (Connect apps → Installed → remover).
- No Auth0, desabilite ou apague o app "Grok Bot — Beagle MCP": os tokens emitidos deixam de renovar. Os access
  tokens já emitidos continuam válidos até expirar; o TTL da API define essa janela.
- No Beagle, remova a routine em Ajustes → Grok Bot (a chave sai do Keychain).
- Não há nada a reverter no cluster.

## Anexo — plugin Tailscale (já instalado)

Estado em 2026-11-28: o Bot já está na tailnet (tabela de fatos). Pendências, em sessão de infra:

- Ler a ACL (admin console ou `tailscale` API) e dizer o que `grokbot-user-300306579`, sem tag, alcança de fato.
  Até essa leitura, "alcança tudo" é hipótese.
- Confirmar se `grok-box-3` (`tag:bots`) também é do Grok Bot e o que `tag:bots` libera.
- `grok-bot-vm-300306579` está offline há 35 dias: candidato a remoção, só com o seu ok.
- Mover o nó ativo para uma tag própria é mudança de ACL, com raio de alcance próprio.

Usar a tailnet como caminho do MCP, só depois que o caminho público funcionar. Exige:

1. HTTPS no hostname da tailnet (Tailscale Serve/Ingress com TLS), porque hoje o Service é HTTP :80.
2. Uma tag dedicada no device do Grok Bot e uma ACL que permita **apenas** `tag:grokbot → beagle-mcp:443`. Sem
   isso, o Bot alcança tudo o que você alcança.
3. O OAuth continua obrigatório: o pod é o mesmo e a auth também. Não reabra `MCP_ALLOW_LEGACY_BEARER` para esse
   caminho.
4. Isso é mudança de ACL da tailnet, que tem um raio de alcance próprio: apresente o quadro de novo antes de
   autorizar.

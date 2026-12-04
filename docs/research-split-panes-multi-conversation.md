# Pesquisa: o store/componentes suportam várias conversas abertas ao mesmo tempo? (#14)

Contexto: painéis divididos (árvore de splits estilo VS Code, ilimitados), cada painel com conversa completa (mensagens + caixa de resposta); sidebar de contato só para o painel focado; URL reflete a conversa focada; só desktop.

## Resposta curta

Não, hoje não. O dashboard inteiro gira em torno de **um único `selectedChatId`** no módulo Vuex `conversations` e do getter `getSelectedChat` (46 arquivos não-teste o consomem). Porém, os **dados** já são por conversa: `allConversations[].messages`, `attachments[id]`, `dataFetched`, `allMessagesLoaded`, rascunhos (`draft-<id>-<mode>`) e typing (`records[id]`) já são indexados por id. O problema é o **ponteiro de seleção** e a **comunicação global** (event bus, atalhos de teclado), não o modelo de dados.

Estratégia recomendada: manter `selectedChatId` como "conversa do painel focado" (preserva URL, sidebar, command bar, atalhos globais) e adicionar `openChatIds` (conjunto dos painéis). Prover o id da conversa a cada painel via `provide/inject` (ex.: `usePaneConversation()`), trocando `getSelectedChat` por `getConversationById(paneId)` apenas na subárvore do painel.

## Inventário

Legenda: **Fácil** = vira por-painel com troca de getter/prop; **Refactor** = exige mudança de lógica; **Global** = deve continuar ligado ao painel focado. Custo: P (< 0,5 dia), M (1-2 dias), G (3+ dias).

### Store (Vuex)

| Local | Dependência | Classe | Custo |
|---|---|---|---|
| `store/modules/conversations/index.js` state `selectedChatId`; `SET_CURRENT_CHAT_WINDOW` / `CLEAR_CURRENT_CHAT_WINDOW` | ponteiro único | Global (vira "focado") + adicionar `openChatIds` | M |
| `index.js` `SET_ALL_CONVERSATION` (l.~70) e `REPLACE_CONVERSATION_LIST` (l.~88) | só preserva mensagens/attachments da conversa selecionada ao recarregar lista (reconexão de websocket); as outras são substituídas e perdem `messages` | Refactor (checar `openChatIds`) — **crítico**, senão painéis não focados esvaziam | P |
| `index.js` `EMPTY_ALL_CONVERSATION` / `keepSelected` (l.~118) | mantém só a selecionada | Refactor (manter todas as abertas) | P |
| `index.js` `ADD_MESSAGE` (l.~350) | emite `BUS_EVENTS.MESSAGE_ADDED` só se for a selecionada (auto-scroll) | Refactor (emitir se em `openChatIds`, com id no payload) | P |
| `index.js` `MUTE_CONVERSATION` / `UNMUTE_CONVERSATION` (l.~288) | mutam a conversa selecionada implicitamente | Fácil (receber id) | P |
| `index.js` remoção/acesso revogado (l.~378, ~399) e `actions.js` l.~679 | limpa seleção se for a removida | Refactor (fechar o painel correspondente) | P |
| `actions.js` `setActiveChat` (l.~396) | seta seleção + busca mensagens | Refactor: separar `openConversation(id)` (fetch) de `focusConversation(id)` | P-M |
| `actions.js` l.~239 (`CLEAR_CURRENT_CHAT_WINDOW` na troca de filtro/lista) | fecha a conversa ao mudar lista | Refactor/decisão de produto (fechar painéis?) | P |
| `getters.js` `getSelectedChat`, `getSelectedChatAttachments(Loaded)`, getters derivados (l.~91, 162-235) | todos derivados da seleção | Fácil: versões `ById` parametrizadas | M |
| `store/modules/draftMessages.js` | `records` já por chave `draft-<id>-<mode>`; mas `replyEditorMode` é **único/global** | Refactor (modo por conversa/painel) | P |
| `store/modules/conversationTypingStatus.js` | já indexado por conversationId | Fácil (nada a fazer) | - |
| `messageTranslateActions.js` | usa seleção | Fácil | P |

### Websocket / notificações

| Local | Dependência | Classe | Custo |
|---|---|---|---|
| `helper/actionCable.js` `onMessageCreated` / `onConversationUpdated` (l.~236, ~260) | quando a lista "all" ignora realtime, só aplica eventos à selecionada | Refactor (checar `openChatIds`) | P |
| `actionCable.js` `onConversationAccessRevoked` (l.~273) | alerta/fecha se for a selecionada | Refactor (fechar painel) | P |
| `actionCable.js` refetch de lista (l.~556) | re-busca só a selecionada | Refactor (re-buscar todas abertas) | P |
| `helper/AudioAlerts/AudioNotificationStore.js` | silencia alerta se for a selecionada | Refactor (silenciar se aberta e janela visível) | P |
| Typing indicators (recebidos) | por id no store | Fácil | - |
| Typing enviado (`ReplyBox.vue` `toggleTyping`) | usa `conversationId` do componente | Fácil quando ReplyBox receber o id do painel | - |

### Componentes da conversa (cada painel)

| Local | Dependência | Classe | Custo |
|---|---|---|---|
| `routes/dashboard/conversation/ConversationView.vue` | lê id da rota, chama `setActiveChat`, renderiza um ConversationBox | Refactor: vira host da árvore de splits; rota = painel focado | G |
| `components/widgets/conversation/ConversationBox.vue` | `getSelectedChat` | Fácil (prop/inject) | P |
| `ConversationHeader.vue`, `MoreActions.vue`, `ReplyEmailHead.vue`, `EmailTranscriptModal.vue`, `ConversationSearchPanel.vue`, `RequestContactInfoButton.vue` | `getSelectedChat` | Fácil | P cada |
| `MessagesView.vue` | `getSelectedChat`, `markMessagesRead` (l.~646), paginação, atalhos `Alt+P/L` (l.~155), escuta `SCROLL_TO_MESSAGE`/`MESSAGE_ADDED` | Refactor: getter fácil; atalhos e bus precisam filtrar por painel focado/id | M |
| `components-next/message/MessageList.vue`, `provider.js` (`getSelectedChatAttachments`), `forward/*` | seleção | Fácil (provider já é um ponto de injeção natural) | P-M |
| `ReplyBox.vue` (~1300 linhas) | `currentChat: getSelectedChat`; rascunho por `conversationIdByRoute` (que na prática é `currentChat.id`); listener de `beforeunload`/visibilidade para salvar rascunho ligado direto (l.~703); atalhos via `useKeyboardEvents` (l.~102); escuta `INSERT_INTO_RICH_EDITOR`, `TOGGLE_REPLY_TO_MESSAGE` | **Refactor** — maior peça: id por prop, atalhos só no painel focado, eventos do bus filtrados por id, múltiplas instâncias salvando rascunhos simultâneos | G |
| `mixins/fileUploadMixin.js`, `composables/useFileUpload.js` | seleção (inbox/canal para limites) | Fácil | P |
| `CollapsedReplyBar.vue`, `GalleryView.vue` | `useKeyboardEvents` | Refactor (atalho só no focado) | P |
| Copilot (`CopilotContainer.vue`, `useCopilotReply.js`, `useCopilotPrompts.js`, `useCaptain.js`) | seleção | Global (segue painel focado) | P |
| `composables/useInbox.js`, `useSlaStatus.js`, `useConversationLabels.js`, `useAgentsList.js`, `useCampaignHistory.js` | `getSelectedChat` sem parâmetro | Fácil: aceitar id opcional (default = focado) | M no total |

### Global (deve seguir o painel focado)

| Local | Observação |
|---|---|
| Rotas (`conversation.routes.js`, `:conversation_id` em 5 variações: inbox/label/team/custom_view/mentions…) | URL = focado; trocar foco faz `router.replace`. Painéis extras podem ir em query (`?panes=…`) se quiser restaurar layout — opcional |
| `ContactPanel.vue`, `ContactInfo.vue`, `ContactConversations.vue`, `ViewAllConversations.vue`, `CustomAttributes.vue`, `SharedFiles.vue`, `ConversationAction.vue`, `ConversationSidebar.vue`, `DashboardApp/Frame.vue` | sidebar do focado — continuam com `getSelectedChat` sem mudança |
| Command bar (`CommandBar.vue`, `useConversationCommands`, `useSnoozeSuggestions`, `useCannedResponseCommands`, `useMacroCommands`, `CmdBarConversationSnooze.vue`) e `useConversationHotKeys` / `useMacroHotKeys` | agem no focado — sem mudança |
| `ConversationItem.vue` (destaque na lista), `EmptyState.vue`, `InboxView.vue`, `KanbanConversationCards.vue`, `useContactConversationNavigation.js` | destaque do focado (opcional: marcar também os abertos); clique na lista abre no painel focado |
| `helper/states.js` | helpers de seleção | 

### Event bus (`emitter` / `BUS_EVENTS`) — risco transversal

`INSERT_INTO_RICH_EDITOR`, `TOGGLE_REPLY_TO_MESSAGE`, `SCROLL_TO_MESSAGE`, `MESSAGE_SENT`, `ON_MESSAGE_LIST_SCROLL`, `MESSAGE_ADDED` são broadcast sem id de conversa. Com N painéis, **todos** reagem (ex.: resposta pronta inserida em todas as caixas). Precisa: incluir `conversationId` no payload e filtrar em cada listener, ou trocar por canal por painel via `provide`. Custo **M**.

### Atalhos de teclado

`useKeyboardEvents` registra no `document`; com N painéis cada atalho dispara N vezes. Solução: composable `usePaneFocus()` e guarda `if (!isFocusedPane) return` (ou registrar só no focado). Afeta `ReplyBox`, `MessagesView`, `CollapsedReplyBar`, `GalleryView`, `MoreActions`. Custo **M**.

### Mark-as-read

`markMessagesRead` é disparado em `MessagesView` quando há não lidas e a conversa está visível. Com painéis, abrir = visível, então marcar lido em todos os painéis abertos é aceitável; decidir se só o focado marca. Custo **P**.

## Estimativa total

| Bloco | Custo |
|---|---|
| Store: `openChatIds`, preservação de mensagens, getters `ById`, actions open/focus | 2-3 dias |
| Websocket/áudio | 0,5-1 dia |
| Injeção de id por painel (ConversationBox, header, mensagens, composables) | 2-3 dias |
| ReplyBox + rascunhos + modo do editor por painel | 2-3 dias |
| Event bus com escopo + atalhos por foco | 1-2 dias |
| Árvore de splits (UI, foco, redimensionar, fechar, URL) | 3-5 dias |
| Testes/ajustes de specs (muitos specs mockam `getSelectedChat`) | 2 dias |
| **Total** | **~12-19 dias** |

## Riscos principais

1. Recarga de lista/reconexão descartando mensagens de painéis não focados (`SET_ALL_CONVERSATION`, `REPLACE_CONVERSATION_LIST`).
2. Event bus e atalhos globais disparando em todos os painéis.
3. `replyEditorMode` global em `draftMessages`.
4. Custo de memória/render com muitos painéis (cada MessagesView mantém lista completa); considerar limite suave.
5. Conflito com divergências do fork (Kanban usa `getSelectedChat`).

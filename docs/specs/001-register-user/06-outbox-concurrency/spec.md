# Passo 06 — Concorrência: dois carteiros, nenhuma carta em dobro

**Feature:** [TASK-001 — RegisterUser](../spec.md) · **Conceito:** Concorrência ·
**Como fazer:** [plan.md](plan.md) · **Status:** 🚧 em andamento

> Leia esta spec primeiro. Para treinar, antes de pedir o plano, tente responder: **como um worker
> pode "reservar" uma linha do banco para que outro worker não pegue a mesma?** E se o worker morrer
> depois de reservar, como a linha volta a ficar livre?

---

## Problema

Hoje a API roda numa instância só. Num sistema de verdade, ela roda em **várias ao mesmo tempo**
(para aguentar mais acessos, ou para não sair do ar durante um deploy). Cada instância tem o seu
`OutboxProcessor`, e cada um faz, a cada 2 segundos, a mesma pergunta ao banco:

```
SELECT ... FROM shared.outbox_messages WHERE status = 'PENDING' ORDER BY occurred_on LIMIT 20
```

As duas instâncias recebem **as mesmas 20 linhas**, as duas enviam todas para o RabbitMQ e as duas
marcam `PUBLISHED`. Resultado: **cada evento sai duas vezes**. Com três instâncias, três vezes.

O Inbox (passo 04) segura o estrago: o consumer percebe a repetida e ignora. Mas:

- o trabalho é feito em dobro (RabbitMQ, rede, banco, consumer), e cresce com cada instância nova;
- nem todo consumidor futuro vai ter Inbox (por exemplo, um serviço de terceiros);
- o log e as métricas ficam mentindo: "200 eventos enviados" quando eram 100.

É como dois carteiros que pegam a **mesma** pilha de cartas no balcão dos Correios, sem combinar
nada. Os dois entregam tudo, e cada casa recebe cada carta duas vezes.

## Termos novos

- **Concorrência**: duas ou mais tarefas mexendo no **mesmo dado** ao mesmo tempo. Não é sobre ser
  rápido (isso é paralelismo, próximo item do mapa): é sobre **não pisar no pé do outro**.
- **Condição de corrida** (*race condition*): quando o resultado depende de quem chega primeiro. O
  "perguntar e depois agir" (`SELECT` e depois `UPDATE`) tem uma janela no meio, e o outro worker
  entra por ela. Você já viu isso no SKU repetido e no Inbox: lá, quem resolveu foi um índice único.
  Aqui não dá para usar um índice único: o problema é **duas leituras** da mesma linha.
- **Lock** (trava): o banco marca uma linha como "em uso por alguém". Quem chega depois espera, ou
  desiste dela e pega outra.

## Requisitos

- **R1.** QUANDO duas ou mais instâncias da API estiverem rodando, cada mensagem `PENDING` DEVE ser
  enviada por **um** worker só a cada tentativa.
- **R2.** QUANDO um worker encontrar mensagens que outro worker já pegou, ele NÃO DEVE ficar esperando
  por elas: DEVE seguir para as próximas mensagens livres.
- **R3.** QUANDO um worker parar no meio do envio (a instância caiu, foi desligada), as mensagens que
  ele tinha pegado DEVEM voltar a ser enviadas por outro worker. Nenhuma mensagem pode ficar presa
  para sempre.
- **R4.** As mensagens DEVEM continuar saindo das mais antigas para as mais novas, dentro do lote de
  cada worker.
- **R5.** Com uma instância só, e com o RabbitMQ fora do ar, o comportamento NÃO DEVE mudar: falha
  continua `PENDING`, com `attempt_count` e `last_error`, e é tentada de novo.
- **R6.** O banco DEVE seguir o `db/schema.sql`: se o passo precisar de colunas novas, usar as que já
  estão previstas lá para `shared.outbox_messages`.

## Critérios de aceite

- [ ] **(R1, R2)** Com **duas** instâncias da API e **200** eventos `PENDING` criados de uma vez:
  - as duas instâncias trabalham (as duas escrevem `Outbox: evento ... enviado` no log);
  - somando os logs, são **exatamente 200** envios, um por evento;
  - o consumer escreve **nenhum** `Mensagem repetida ignorada`;
  - no fim, as 200 linhas estão `PUBLISHED`.
- [ ] **(antes)** O mesmo teste **antes** do passo mostra o problema: mais de 200 envios e várias
  `Mensagem repetida ignorada`.
- [ ] **(R3)** Derrubar uma instância no meio do envio → as mensagens que ela tinha pegado acabam
  `PUBLISHED`, enviadas pela outra instância.
- [ ] **(R4)** Com uma instância, os eventos saem em ordem de `occurred_on`.
- [ ] **(R5)** RabbitMQ parado → linhas continuam `PENDING` com `attempt_count` subindo; ao religar,
  são enviadas.
- [ ] Cadastro, Inbox e dead letter continuam funcionando como antes.

## Fora do escopo

- **Concorrência no estoque** (duas pessoas comprando o último item). É o outro exemplo clássico do
  item 4 do mapa, mas precisa de Pedido e estoque, que ainda não existem. Vira um passo próprio
  quando a feature de pedidos chegar (com a coluna `version` do `schema.sql`, concorrência otimista).
- **Esperar mais entre as tentativas** (`next_attempt_on`, *backoff*) → Circuit Breaker.
- **Enviar várias mensagens ao mesmo tempo dentro de um worker** → Paralelismo, próximo item do mapa.
- **Garantia de ordem entre instâncias diferentes.** Com dois workers, o evento B pode sair antes do
  A se estiverem em lotes diferentes. Para o `UserRegistered` isso não importa.

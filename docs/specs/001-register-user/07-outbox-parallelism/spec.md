# Passo 07 — Paralelismo: esvaziar a caixa de saída mais rápido

**Feature:** [TASK-001 — RegisterUser](../spec.md) · **Conceito:** Paralelismo ·
**Como fazer:** [plan.md](plan.md) · **Status:** 🚧 em andamento

> Leia esta spec primeiro. Para treinar, antes de pedir o plano, tente responder: **onde o worker
> passa a maior parte do tempo hoje?** E, se ele enviar várias mensagens ao mesmo tempo, **o que não
> pode ser usado por duas tarefas de uma vez?**

---

## Problema

Imagine uma promoção na TV: **1.000 pessoas** se cadastram no mesmo minuto. São 1.000 eventos
`PENDING` na caixa de saída. Quanto tempo o `OutboxProcessor` leva para enviar todos?

Hoje, a cada 2 segundos, ele pega **20** mensagens e envia **uma de cada vez**. Só a conta já mostra o
teto: 20 mensagens a cada 2 segundos = **10 por segundo**, por instância. Para 1.000 eventos, uns
**100 segundos**. Durante esse tempo, quem se cadastrou no fim da fila espera quase dois minutos para
ter o carrinho aberto.

Esse tempo tem duas causas:

1. **O worker dorme mesmo com trabalho na mesa.** Ele envia as 20 em alguns milissegundos e depois
   espera o despertador de 2 segundos, mesmo com 980 mensagens ainda esperando.
2. **O worker envia uma mensagem de cada vez.** Cada envio espera o RabbitMQ responder "recebi"
   (*publisher confirms*) antes de começar o próximo. Na maior parte desse tempo, o worker não está
   trabalhando: está **esperando a rede**.

É como um caixa de supermercado que atende um cliente, espera a maquininha do cartão aprovar sem
fazer mais nada, e só depois chama o próximo. E, depois de cada 20 clientes, ainda tira um intervalo
de 2 segundos, com a fila dobrando o corredor.

## Termos novos

- **Paralelismo**: fazer **várias tarefas ao mesmo tempo** para terminar mais rápido. Aqui, enviar
  várias mensagens do lote de uma vez, em vez de uma depois da outra.
- **Concorrência x paralelismo**: no passo 06, a preocupação era **não pisar no pé do outro** (duas
  instâncias, o mesmo dado). Aqui é **ganhar tempo** (uma instância fazendo várias coisas juntas).
  Os dois se encontram: quem faz coisas em paralelo precisa cuidar para as tarefas não usarem o mesmo
  objeto ao mesmo tempo.
- **Grau de paralelismo**: quantas tarefas podem rodar **ao mesmo tempo**. Sem limite, mil mensagens
  viram mil envios simultâneos e derrubam quem recebe. É o número de caixas abertos no supermercado.
- **Thread-safe**: um objeto que aguenta ser usado por duas tarefas ao mesmo tempo sem se
  atrapalhar. Muitos objetos **não** são. O `DbContext`, por exemplo.

## Requisitos

- **R1.** QUANDO o lote vier **cheio** (havia pelo menos 20 pendentes) e todos os envios derem certo, o
  worker DEVE buscar o próximo lote **na hora**, sem esperar os 2 segundos. QUANDO o lote vier
  incompleto, vazio, ou tiver alguma falha, ele DEVE esperar os 2 segundos, como hoje.
- **R2.** Dentro de um lote, o worker DEVE enviar **várias mensagens ao mesmo tempo**, com um limite
  fixo de envios simultâneos.
- **R3.** QUANDO o envio de uma mensagem falhar, as outras do mesmo lote DEVEM seguir o seu caminho: as
  que foram enviadas ficam `PUBLISHED`, as que falharam continuam `PENDING`, com `attempt_count` e
  `last_error`.
- **R4.** O `ApplicationDbContext` NÃO DEVE ser usado por duas tarefas ao mesmo tempo.
- **R5.** O que o passo 06 garantiu DEVE continuar valendo: duas instâncias não enviam a mesma mensagem,
  e as mensagens de um worker que morreu voltam para os outros.
- **R6.** QUANDO a API desligar no meio de um lote, nenhuma mensagem DEVE ficar marcada `PUBLISHED`
  sem ter sido enviada.
- **R7.** A ordem **dentro** de um lote deixa de ser garantida (o evento 5 pode sair antes do 3). Isso é
  aceito: para o `UserRegistered`, cada evento é de um usuário diferente e a ordem entre eles não importa.

## Critérios de aceite

- [ ] **Medir antes de mudar.** Com uma instância, criar 1.000 eventos `PENDING` e medir quanto tempo
  leva até não sobrar nenhum. Medir três versões: a de hoje, só com o R1, e com R1 + R2. O plano deve
  mostrar as três medições.
- [ ] **(R1)** Com 1.000 pendentes, o log mostra lotes seguidos, sem o intervalo de 2 segundos entre
  eles. Com 1 pendente só, o worker continua esperando 2 segundos entre as rodadas.
- [ ] **(R2)** A versão com R1 + R2 esvazia os 1.000 eventos **mais rápido** que a versão só com R1.
- [ ] **(R3)** RabbitMQ fora do ar → nenhuma mensagem vira `PUBLISHED`, todas continuam `PENDING` com
  `attempt_count` subindo; ao religar, todas saem.
- [ ] **(R5)** Duas instâncias com 1.000 eventos → 1.000 envios no total e nenhuma
  `Mensagem repetida ignorada`.
- [ ] Cadastro, Inbox e dead letter continuam funcionando como antes.

## Fora do escopo

- **Paralelismo no consumer** (processar várias mensagens da fila ao mesmo tempo). Também é um bom
  exercício, mas um lugar de cada vez.
- **Lotes maiores ou intervalo menor.** Mudar os números (`BatchSize`, `Interval`) é ajuste fino. O
  passo é sobre a técnica, não sobre achar o número perfeito.
- **Backoff quando o RabbitMQ está fora.** Pelo R1, um lote com falha já faz o worker esperar os 2
  segundos normais. Esperar cada vez mais → Circuit Breaker.

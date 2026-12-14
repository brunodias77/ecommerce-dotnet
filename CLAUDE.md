# CLAUDE.md

Guia para o Claude trabalhar neste projeto.

## Sobre o projeto

E-commerce de estudo em **C# / .NET 10**. O dono do projeto é **desenvolvedor júnior** e o objetivo principal é **aprender**, não entregar um sistema de produção.

Conceitos que o projeto deve ensinar (nesta ordem, aproximadamente):

1. RabbitMQ (mensageria)
2. Outbox Pattern
3. Inbox Pattern
4. Concorrência
5. Paralelismo
6. Circuit Breaker
7. Redis (cache)
8. Rate Limit
9. idempotência

## Estrutura

`Ecommerce.sln` tem quatro pastas de solução:

- `api` – endpoints HTTP (Controllers)
- `application` – casos de uso / regras do fluxo
- `domain` – entidades (Produto, Pedido, etc.)
- `infrastructure` – banco, RabbitMQ, Redis, etc.

Infra local: `docker/docker-compose.yaml` (Postgres, RabbitMQ, Redis).

## Banco de dados

- PostgreSQL. O banco é criado **aos poucos com migrations do Entity Framework Core**, só com as tabelas que o passo atual precisa.
- `db/schema.sql` é apenas **referência** do modelo completo (nomes, colunas, constraints). Não é executado. Ao criar uma entidade/migration, seguir o que está nele.

## Regra principal: specs em `docs/` (Spec-Driven Development enxuto)

- **Não mexer em nada no código do projeto** (`src/`, `.csproj`, migrations, `docker/`, `scripts/` etc.) a não ser que o usuário mande explicitamente. Ler o código para entender é permitido; escrever, só em `docs/`.
- **Todo código que o usuário pedir deve ser escrito no `plan.md` do passo**, não direto nos arquivos do projeto. Ele vai ler, entender e digitar o código por conta própria para aprender.
- **Cada passo fica numa pasta com o nome da ação** (ex.: `07-outbox-parallelism`), com os dois arquivos de spec dentro.
- Estrutura:
  - `docs/roadmap.md`: mapa da jornada, link para o passo atual e histórico (uma linha por passo concluído).
  - `docs/decisions.md`: decisões que valem para tudo (D1, D2...). Decisão nova entra aqui com o próximo número.
  - `docs/specs/<NNN-feature>/spec.md`: a feature inteira (ex.: `001-register-user`, a TASK-001) e a tabela de fatias/passos com status.
  - `docs/specs/<NNN-feature>/<NN-passo>/spec.md`: **o quê e por quê**. Problema, requisitos no formato EARS ("QUANDO ..., ... DEVE ..."), critérios de aceite (checklist ligado aos requisitos) e "fora do escopo". Sem código de solução.
  - `docs/specs/<NNN-feature>/<NN-passo>/plan.md`: **como**. Termos novos, código, comandos, como testar, "para pensar" e um checklist no fim.
- Dois arquivos por passo, não mais. Passo pequeno = spec curta. Nada de cerimônia além disso.
- Fluxo de um passo novo: escrever o `spec.md` primeiro (o usuário pode revisar e tentar resolver sozinho), depois o `plan.md`, atualizar o "Passo atual" do `roadmap.md` e a tabela de fatias da feature.
- No `plan.md`, cada bloco de código deve vir com:
  - **Onde** colocar, sempre como **link markdown clicável** para o arquivo, com caminho relativo ao `plan.md` (a raiz do repo fica em `../../../../`). Ex.: `**Onde:** [src/Infrastructure/Outbox/OutboxProcessor.cs](../../../../src/Infrastructure/Outbox/OutboxProcessor.cs)`. Se o arquivo ainda não existe, o link aponta para onde ele vai ser criado, marcado como **(arquivo novo)**.
  - Em mudanças pontuais num arquivo que já existe, um **link com âncora de linha** para cada ponto de edição (ex.: `[linha 27](../../../../src/.../Arquivo.cs#L27)`), com o aviso de que as linhas são do arquivo **antes** das mudanças e que elas devem ser feitas **de baixo para cima**.
  - A tabela "Arquivos deste passo" também usa links, assim como scripts e classes citados no texto.
  - Modelo de referência: `docs/specs/001-register-user/07-outbox-parallelism/plan.md`.
  - **O que** o código faz, explicado em português simples.
  - **Por que** ele existe (qual problema resolve).
  - Comentários curtos dentro do próprio código nas linhas importantes.
  - Comandos necessários (`dotnet add package ...`, `docker run ...`) e **como testar** (ex.: `curl`, Swagger).
- Ao concluir um passo: marcar ✅ na tabela de fatias da feature e mover um resumo de uma linha para o "Histórico" do `roadmap.md`.

## Como escrever o código

- **O mais simples possível.** Nada de abstração "para o futuro".
- **O menor número de arquivos possível.** Prefira juntar classes relacionadas no mesmo arquivo.
- Use **Controllers** (não Minimal API). A API não vai ser pequena: os Controllers organizam as rotas por recurso (ex.: `ProductsController`, `OrdersController`), um arquivo por Controller.
- Evite bibliotecas extras quando o próprio .NET resolve (ex.: Rate Limit nativo do ASP.NET Core). Quando precisar de uma (ex.: Polly para Circuit Breaker), explique o motivo.
- Nomes de classes e variáveis claros; código em inglês, explicações em português.
- Um conceito novo por passo. Não misturar RabbitMQ e Redis no mesmo passo, por exemplo.
- Infra local via Docker (`docker run` ou um único `docker-compose.yml`).

## Tom das explicações

- Português, linguagem simples, como se explicasse para um colega júnior.
- Usar analogias do dia a dia quando ajudar.
- Explicar termos técnicos na primeira vez que aparecem.
- **Vale para os dois arquivos do passo (`spec.md` e `plan.md`): escrever de forma que um dev júnior entenda.** Na prática:
  - Frases curtas e diretas. Um assunto por parágrafo.
  - Começar pelo problema concreto ("o que dá errado hoje"), antes de qualquer requisito ou solução.
  - Nada de jargão sem explicação: cada termo novo ganha uma frase simples (e, se ajudar, uma analogia) na primeira vez.
  - Requisitos EARS com palavras do dia a dia; se um requisito precisar de contexto, explicar logo abaixo dele.
  - Mostrar exemplos concretos (valores, um cenário passo a passo, um diagrama em texto) em vez de só descrever em abstrato.
  - Não pular etapas do raciocínio: se algo "é óbvio" para um dev sênior, escrever mesmo assim.

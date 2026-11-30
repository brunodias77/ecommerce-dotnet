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

## Regra principal: o arquivo `proximo-passo.md`

- **Todo código que o usuário pedir deve ser escrito em `proximo-passo.md`**, não direto nos arquivos do projeto (a não ser que ele peça explicitamente). Ele vai ler, entender e digitar o código por conta própria para aprender.
- Cada bloco de código deve vir com:
  - **Onde** colocar (caminho do arquivo).
  - **O que** o código faz, explicado em português simples.
  - **Por que** ele existe (qual problema resolve).
  - Comentários curtos dentro do próprio código nas linhas importantes.
  - Comandos necessários (`dotnet add package ...`, `docker run ...`) e **como testar** (ex.: `curl`, Swagger).
- Ao começar um passo novo, substituir o conteúdo da seção "Passo atual" e mover um resumo de uma linha para "Histórico".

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

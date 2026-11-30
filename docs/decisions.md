# Decisões do projeto

Valem para todas as entidades, migrations e passos. Volte aqui quando tiver dúvida.
Decisão nova entra aqui com o próximo número (D8, D9...).

## D1. Nomes em `snake_case` (ex.: `created_at`, `reserved_stock`)

O Postgres transforma em minúsculo todo nome que **não** está entre aspas. Com
PascalCase (`Products`) você teria que escrever `SELECT * FROM "Products"` para sempre.
Com `snake_case`, escreve só `SELECT * FROM products`.

O EF Core, por padrão, usa o nome da classe C#. Para converter automaticamente, vamos usar
o pacote **`EFCore.NamingConventions`**. Sem ele, você teria que escrever
`.HasColumnName("created_at")` em cada propriedade de cada entidade.

> **Exceção: tabelas do Identity.** Elas mantêm o nome do `schema.sql` (`users."AspNetUsers"`),
> definido no `ApplicationDbContext`, mas as colunas também saem em `snake_case` (`user_name`).
> No `psql`, use aspas só no nome da tabela: `select * from users."AspNetUsers"`.

## D2. O `id` é gerado no C#, com `Guid.CreateVersion7()`

A sua classe `Entity` recebe o `id` pelo construtor. Quem cria a entidade gera o `id`:

```csharp
var product = new Product(Guid.CreateVersion7(), name, price, now); // id nasce no C#, antes de salvar
```

- **Por que no C#?** Você já sabe o `id` antes de ir ao banco. Isso é útil no Outbox, quando
  a mensagem precisar do `id` do pedido.
- **Por que versão 7?** O UUID v7 começa com a data/hora, então os ids novos ficam sempre
  "no fim da fila". É como guardar livros novos no fim da estante em vez de abrir espaço no
  meio: o índice do banco fica arrumado e rápido.

## D3. Status = `enum` do C# salvo como texto + `CHECK`

O EF Core **não sabe criar `DOMAIN`**. A mesma proteção sai com um `CHECK` na tabela.

Um cuidado: `.HasConversion<string>()` salva o nome do enum **do jeito que está escrito no C#**
(`OutOfStock`), mas o `schema.sql` usa `OUT_OF_STOCK`. Por isso o conversor vai escrito à mão:

```csharp
builder.Property(p => p.Status)
    .HasConversion(
        status => JsonNamingPolicy.SnakeCaseUpper.ConvertName(status.ToString()), // OutOfStock -> "OUT_OF_STOCK"
        text => Enum.Parse<ProductStatus>(text.Replace("_", ""), true))           // "OUT_OF_STOCK" -> OutOfStock
    .HasMaxLength(20);

builder.ToTable(t => t.HasCheckConstraint(
    "chk_products_status",
    "status IN ('DRAFT', 'ACTIVE', 'INACTIVE', 'OUT_OF_STOCK', 'DISCONTINUED')"));
```

`JsonNamingPolicy` vem do `System.Text.Json`, que já faz parte do .NET (nenhum pacote extra).

## D4. A hora vem de fora: o domínio recebe `now` como parâmetro

O domínio **nunca** lê `DateTime.UtcNow` sozinho. Quem chama (a `application`) pega a hora
no `TimeProvider` do .NET e passa para a entidade:

```csharp
public void ChangePrice(decimal newPrice, DateTimeOffset now)
{
    Price = newPrice;
    UpdatedAt = now; // o domínio não sabe de onde veio a hora, só usa
}
```

**Por quê?** Nos testes você passa a data que quiser (`new DateTimeOffset(2026, 1, 1, ...)`)
e testa expiração, prazo e validade sem esperar o relógio andar.

- O relógio de verdade é registrado no `Program.cs`: `builder.Services.AddSingleton(TimeProvider.System)`.
- Nos testes de integração entra o `FakeTimeProvider` (pacote
  `Microsoft.Extensions.TimeProvider.Testing`), um relógio que você adianta na mão.

## D5. O que o EF Core não cria sozinho

Views, functions e triggers não têm comando no EF. Quando precisarmos de uma, ela vai num
`migrationBuilder.Sql("...")` dentro da migration. Nenhuma das primeiras migrations precisa disso.

## D6. Respostas de erro no padrão RFC 9457 (Problem Details)

A **RFC 9457** é o padrão da internet para "como uma API HTTP descreve um erro". Ela substitui a
antiga RFC 7807. Em vez de cada API inventar seu formato (`{"erro": "..."}`, `{"message": "..."}`),
todo erro sai com o mesmo "envelope", com `Content-Type: application/problem+json`:

| Campo      | O que é                                               | Exemplo                                               |
| ---------- | ----------------------------------------------------- | ----------------------------------------------------- |
| `type`     | Link que identifica o **tipo** de problema            | `https://tools.ietf.org/html/rfc9110#section-15.5.10` |
| `title`    | Resumo curto do tipo, igual para todas as ocorrências | `Conflict`                                            |
| `status`   | O status HTTP, repetido no corpo                      | `409`                                                 |
| `detail`   | Explicação **desta** ocorrência, para humanos         | `Já existe um produto com este SKU.`                  |
| `instance` | Onde aconteceu                                        | `/api/v1/products`                                    |

A RFC permite **campos extras** ("extensões"). Usamos três:

- `code`: o código estável do nosso `Error` (`PRODUCT_SKU_TAKEN`). O front-end decide pelo
  `code`, nunca pelo texto do `detail`, que pode mudar ou ser traduzido.
- `errors`: em erro de validação, a lista com **todos** os problemas, cada um com `code`,
  `detail` e `pointer` (o campo do corpo, em JSON Pointer: `#/price`). É o formato do exemplo da
  seção 3 da própria RFC.
- `traceId`: o ASP.NET acrescenta sozinho. Serve para achar a requisição no log.

É como o formulário padrão de reclamação de uma companhia aérea: qualquer funcionário sabe onde
fica cada informação, sem precisar ler um texto livre. Tudo isso é nativo do ASP.NET Core
(`AddProblemDetails`), sem pacote extra.

## D7. Erros num catálogo por entidade (`UserErrors`, `ProductErrors`)

Todo erro (mensagem + código + campo) é escrito **uma vez só**, num catálogo da entidade, no
`Domain`. Validadores, casos de uso e a `Infrastructure` usam o erro pronto
(`AddError(UserErrors.EmailRequired)`), nunca o texto solto.

- **Código no padrão `<ENTIDADE>_<CAMPO>_<PROBLEMA>`**: `USER_EMAIL_TAKEN`, `PRODUCT_SKU_TOO_LONG`.
  Quando não há campo: `PRODUCT_NOT_FOUND`.
- **Mensagem que depende de um valor** vira método: `UserErrors.PasswordTooShort(8)`.
- **Erro de biblioteca** (Identity, Postgres) é traduzido para o catálogo na `Infrastructure`. A
  biblioteca só diz **qual** regra falhou; o texto e o código são sempre os nossos.

## Colinha: do `schema.sql` para o EF Core

| No `schema.sql`                             | No EF Core                                                                       |
| ------------------------------------------- | -------------------------------------------------------------------------------- |
| nomes `snake_case`                          | `options.UseNpgsql(...).UseSnakeCaseNamingConvention()`                          |
| `catalog.products` (schema + tabela)        | `builder.ToTable("products", "catalog")`                                         |
| `CHECK (price >= 0)`                        | `builder.ToTable(t => t.HasCheckConstraint("chk_products_price", "price >= 0"))` |
| `DOMAIN` de status                          | `enum` + `.HasConversion<string>()` + `HasCheckConstraint` (D3)                  |
| `UNIQUE INDEX ... WHERE deleted_at IS NULL` | `builder.HasIndex(p => p.Sku).IsUnique().HasFilter("deleted_at IS NULL")`        |
| `GENERATED ALWAYS AS (...) STORED`          | `.HasComputedColumnSql("stock - reserved_stock", stored: true)`                  |
| `version` (concorrência otimista)           | `.IsConcurrencyToken()`                                                          |
| `CREATE EXTENSION citext`                   | `modelBuilder.HasPostgresExtension("citext")`                                    |
| view / function / trigger                   | `migrationBuilder.Sql("...")` dentro da migration                                |
| (não existe no banco) eventos de domínio    | `builder.Ignore(o => o.DomainEvents)` em todo `AggregateRoot`                    |

> O texto dentro de `HasFilter` e `HasCheckConstraint` é SQL puro: use o nome da **coluna**
> (`deleted_at`), não o da propriedade C# (`DeletedAt`).

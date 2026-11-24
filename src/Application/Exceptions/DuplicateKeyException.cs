namespace Application.Exceptions;

// O banco recusou a gravação porque um índice único já tinha aquele valor (ex.: SKU repetido). É nossa: o Application não pode conhecer as exceções do EF Core nem do Postgres.
public sealed class DuplicateKeyException(string constraintName, Exception innerException) : Exception($"Valor repetido no índice único '{constraintName}'.", innerException)
{
    // Nome do índice que recusou, ex.: "uq_products_sku" (o mesmo nome do db/schema.sql).
    public string ConstraintName { get; } = constraintName;
}
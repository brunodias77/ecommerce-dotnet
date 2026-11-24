using Application.Common;
using Application.Exceptions;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Storage;
using Npgsql;

namespace Infrastructure.Persistence;

// A implementação do IUnitOfWork com EF Core. O DbContext já anota as mudanças sozinho;
// aqui só traduzimos o que é do EF/Postgres para o que o Application entende.
public sealed class UnitOfWork(ApplicationDbContext db) : IUnitOfWork
{
    public async Task SaveChangesAsync(CancellationToken cancellationToken = default)
    {
        try
        {
            await db.SaveChangesAsync(cancellationToken);
        }
        catch (DbUpdateException exception) when (exception.InnerException is PostgresException
                                                  {
                                                      SqlState: PostgresErrorCodes.UniqueViolation // 23505
                                                  } postgres)
        {
            // O Application não conhece PostgresException: entregamos a nossa DuplicateKeyException.
            throw new DuplicateKeyException(postgres.ConstraintName ?? "", exception);
        }
    }

    public async Task<ITransaction> BeginTransactionAsync(CancellationToken cancellationToken = default) =>
        new EfTransaction(await db.Database.BeginTransactionAsync(cancellationToken));

    // Embrulha a transação do EF (IDbContextTransaction) na nossa interface ITransaction.
    private sealed class EfTransaction(IDbContextTransaction transaction) : ITransaction
    {
        public Task CommitAsync(CancellationToken cancellationToken = default) => transaction.CommitAsync(cancellationToken);

        public ValueTask DisposeAsync() => transaction.DisposeAsync(); // sem Commit antes = rollback
    }
}

namespace Application.Common;

// Unit of Work: os repositórios só "anotam" mudanças (Add...). Quem grava tudo de uma vez é o SaveChangesAsync.
// É como o carrinho do supermercado: você vai colocando os itens, e só paga (grava) no caixa.
public interface IUnitOfWork
{
    // Grava no banco tudo o que os repositórios anotaram, numa tacada só.
    // Lança DuplicateKeyException se o banco recusar por causa de um índice único.
    Task SaveChangesAsync(CancellationToken cancellationToken = default);

    // Para fluxos que gravam em mais de uma etapa (ex.: o Identity salva o usuário sozinho, e
    // depois salvamos o perfil). Tudo entre o Begin e o CommitAsync entra junto, ou nada entra.
    Task<ITransaction> BeginTransactionAsync(CancellationToken cancellationToken = default);
}

public interface ITransaction : IAsyncDisposable
{
    // Confirma a transação. Se o código sair antes disto (return ou exceção), o DisposeAsync desfaz tudo.
    Task CommitAsync(CancellationToken cancellationToken = default);
}

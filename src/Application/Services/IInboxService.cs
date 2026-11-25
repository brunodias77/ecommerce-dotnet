namespace Application.Services;

// A "lista de convidados" de quem consome mensagens: anota quais mensagens cada módulo já processou. Quem implementa é a Infrastructure (InboxService), com uma tabela no Postgres.
public interface IInboxService
{
    // Anota que o módulo (ex.: "cart") recebeu a mensagem. Devolve true na PRIMEIRA vez e false se a mensagem já estava anotada (é repetida). Roda dentro da transação do IUnitOfWork: se a transação for desfeita, a anotação também é.
    Task<bool> TryRegisterAsync(string consumer, Guid messageId, string eventType, CancellationToken cancellationToken = default);
}
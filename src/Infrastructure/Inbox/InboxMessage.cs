namespace Infrastructure.Inbox;

// Uma linha da tabela shared.inbox_messages: "o módulo X já processou a mensagem Y".
// Como o OutboxMessage, é um detalhe de entrega de mensagens, então mora na Infrastructure.
public sealed class InboxMessage
{
    public string ConsumerModule { get; private set; } = null!; // quem consumiu, ex.: "cart"
    public string MessageId { get; private set; } = null!;      // o EventId da mensagem
    public string EventType { get; private set; } = null!;      // ex.: "users.user-registered"
    public DateTimeOffset ReceivedOn { get; private set; }
    public DateTimeOffset? ProcessedOn { get; private set; }
    public InboxStatus Status { get; private set; }

    private InboxMessage() { } // usado só pelo EF Core (as linhas são inseridas pelo InboxService, em SQL)
}

// Os mesmos valores do DOMAIN shared.inbox_status do schema.sql.
// Neste passo só usamos Processed: a anotação e o efeito são gravados juntos, na mesma transação.
public enum InboxStatus
{
    Processing,
    Processed,
    Failed
}
namespace Infrastructure.Outbox;

// Os mesmos valores do DOMAIN shared.outbox_status do schema.sql. Processing e Failed ainda não são usados: chegam quando tivermos vários workers e mensagens com defeito.
public enum OutboxStatus
{
    Pending,
    Processing,
    Published,
    Failed
}

// Uma linha da tabela shared.outbox_messages: um evento esperando para ser enviado ao RabbitMQ. Não é do Domain: é um detalhe de como a gente entrega mensagens, por isso mora na Infrastructure.
public sealed class OutboxMessage
{
    public Guid Id { get; private set; }                     // o mesmo EventId do evento
    public string EventType { get; private set; } = null!;   // a routing key, ex.: "users.user-registered"
    public string Payload { get; private set; } = null!;     // o evento em JSON, pronto para enviar
    public DateTimeOffset OccurredOn { get; private set; }
    public OutboxStatus Status { get; private set; }
    public int AttemptCount { get; private set; }            // quantas vezes tentamos enviar
    public string? LastError { get; private set; }           // o erro da última tentativa que falhou
    public DateTimeOffset? ProcessedOn { get; private set; } // quando foi enviado com sucesso

    private OutboxMessage() { } // usado só pelo EF Core
    
    public OutboxMessage(Guid id, string eventType, string payload, DateTimeOffset occurredOn)
    {
        Id = id;
        EventType = eventType;
        Payload = payload;
        OccurredOn = occurredOn;
        Status = OutboxStatus.Pending; // nasce esperando o OutboxProcessor
    }

    public void MarkPublished(DateTimeOffset now)
    {
        Status = OutboxStatus.Published;
        ProcessedOn = now;
        AttemptCount++;
        LastError = null;
    }

    public void MarkAttemptFailed(string error)
    {
        // continua PENDING: o OutboxProcessor tenta de novo na proxima rodada
        AttemptCount++;
        LastError = error.Length > 2000 ? error[..2000] : error; // a coluna aceita ate 2000
    }
}
using System.Text;
using System.Text.Json;
using Application.Events;
using Application.Services;
using RabbitMQ.Client;

namespace Infrastructure.Messaging;

// Envia para o RabbitMQ uma mensagem que já está pronta (em JSON). Quem chama é o OutboxProcessor. Quem publica não sabe quem vai ler: só entrega na "agência" (exchange) com um endereço (routing key).
public sealed class RabbitMqPublisher(IConnection connection)
{   
    // A exchange de todos os eventos do sistema. "topic" = entrega pela routing key (ex.: "users.user-registered").
    public const string EventsExchange = "ecommerce.events";

    public async Task PublishAsync(string routingKey, Guid messageId, string payload, CancellationToken cancellationToken)
    {
        // Um canal por publicação: simples e seguro (um canal não deve ser usado por duas threads ao mesmo tempo). Publisher confirms ligado: o BasicPublishAsync só termina quando o RabbitMQ confirma que recebeu.
        await using var channel = await connection.CreateChannelAsync(new CreateChannelOptions(publisherConfirmationsEnabled: true, publisherConfirmationTrackingEnabled: true), cancellationToken);
        // Declarar é idempotente: cria se não existir, não faz nada se já existir igual. durable = a exchange sobrevive a um restart do RabbitMQ.
        await channel.ExchangeDeclareAsync(EventsExchange, ExchangeType.Topic, durable: true, cancellationToken: cancellationToken);
        var properties = new BasicProperties
        {
            ContentType = "application/json",
            MessageId = messageId.ToString(), // o EventId: o Inbox vai usar para não processar duas vezes
            Persistent = true // a mensagem é gravada em disco: sobrevive a um restart do RabbitMQ
        };
        await channel.BasicPublishAsync(EventsExchange, routingKey, mandatory: false, basicProperties: properties, body: Encoding.UTF8.GetBytes(payload), cancellationToken: cancellationToken);
    }
}

using System.Text.Json;
using Application.Events;
using Application.UseCases;
using Application.UseCases.Cart;
using Domain.Common;
using Infrastructure.Messaging;
using RabbitMQ.Client;
using RabbitMQ.Client.Events;

namespace Api.Consumers;

// Faz o papel do módulo Cart: escuta "usuário cadastrado" e chama o caso de uso do Cart.
// BackgroundService = uma tarefa que roda em segundo plano enquanto a API estiver de pé.
public sealed class UserRegisteredConsumer(IConnection connection, ILogger<UserRegisteredConsumer> logger, IServiceScopeFactory scopeFactory) : BackgroundService
{
    // A "caixa postal" do Cart. Cada módulo interessado no evento tem a sua fila.
    private const string QueueName = "cart.user-registered";

    // Para onde vão as mensagens que não deu para processar: o "setor de devolvidas".
    private const string DeadLetterExchange = "ecommerce.dead-letter";
    private const string DeadLetterQueueName = "cart.user-registered.dead-letter";

    // Quantas vezes o RabbitMQ entrega a mesma mensagem antes de desistir e mandar para a dead letter.
    private const int MaxDeliveries = 5;

    // Espera antes de devolver para a fila. Sem isso, as 5 tentativas acabariam em milissegundos,
    // antes de o banco ter tempo de voltar.
    private static readonly TimeSpan RetryDelay = TimeSpan.FromSeconds(2);

    private IChannel? _channel;

    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
        var channel = await connection.CreateChannelAsync(cancellationToken: stoppingToken);
        _channel = channel;

        // 1. A dead letter: uma exchange só para devolvidas, e a fila do Cart ligada nela.
        await channel.ExchangeDeclareAsync(DeadLetterExchange, ExchangeType.Direct, durable: true, cancellationToken: stoppingToken);
        await channel.QueueDeclareAsync(DeadLetterQueueName, durable: true, exclusive: false, autoDelete: false, cancellationToken: stoppingToken);
        await channel.QueueBindAsync(DeadLetterQueueName, DeadLetterExchange, routingKey: QueueName, cancellationToken: stoppingToken);

        // 2. A fila principal, agora com "regras da casa" (os arguments).
        await channel.ExchangeDeclareAsync(RabbitMqPublisher.EventsExchange, ExchangeType.Topic, durable: true, cancellationToken: stoppingToken);
        await channel.QueueDeclareAsync(QueueName, durable: true, exclusive: false, autoDelete: false,
            arguments: new Dictionary<string, object?>
            {
                ["x-queue-type"] = "quorum",                     // fila quorum: ela conta as entregas sozinha
                ["x-delivery-limit"] = MaxDeliveries - 1,        // conta as DEVOLUÇÕES: 4 devoluções = 5 entregas
                ["x-dead-letter-exchange"] = DeadLetterExchange, // passou do limite (ou nack sem requeue): vai para cá...
                ["x-dead-letter-routing-key"] = QueueName        // ...com este endereço, e cai na dead letter do Cart
            },
            cancellationToken: stoppingToken);
        await channel.QueueBindAsync(QueueName, RabbitMqPublisher.EventsExchange, UserRegisteredIntegrationEventV1.RoutingKey, cancellationToken: stoppingToken);

        // No máximo 10 mensagens "na mão" sem confirmar. O resto espera na fila.
        await channel.BasicQosAsync(prefetchSize: 0, prefetchCount: 10, global: false, cancellationToken: stoppingToken);

        var consumer = new AsyncEventingBasicConsumer(channel);
        consumer.ReceivedAsync += async (_, delivery) =>
        {
            // Erro tipo 1: a mensagem em si está estragada. Tentar de novo nunca vai dar certo.
            var message = TryDeserialize(delivery.Body);
            if (message is null)
            {
                logger.LogError("Mensagem com defeito (não é um UserRegistered válido): vai direto para a dead letter");
                // requeue: false numa fila com dead letter = "não volta para a fila, vai para as devolvidas".
                await channel.BasicNackAsync(delivery.DeliveryTag, multiple: false, requeue: false);
                return;
            }

            try
            {
                // O consumer vive a aplicação inteira, mas o caso de uso (e o DbContext dele) é "um por
                // requisição". Cada mensagem ganha um escopo novo, como se fosse uma requisição HTTP.
                using var scope = scopeFactory.CreateScope();
                var handleUserRegistered = scope.ServiceProvider
                    .GetRequiredService<IUseCase<HandleUserRegisteredInput, Result<HandleUserRegisteredOutput>>>();

                var result = await handleUserRegistered.ExecuteAsync(
                    new HandleUserRegisteredInput(message.EventId, message.UserId), stoppingToken);

                if (result.Value.AlreadyProcessed)
                    logger.LogInformation("Mensagem repetida ignorada: evento {EventId} já foi processado", message.EventId);
                else
                    logger.LogInformation("Carrinho seria aberto para o usuário {UserId} (evento {EventId})", message.UserId, message.EventId);

                // ack = "recebi e processei, pode apagar da fila". Repetida também leva ack.
                await channel.BasicAckAsync(delivery.DeliveryTag, multiple: false);
            }
            catch (OperationCanceledException) when (stoppingToken.IsCancellationRequested)
            {
                // A API está desligando no meio do processamento. Não dá ack nem nack: quando o canal
                // fechar, o RabbitMQ devolve sozinho para a fila tudo o que ficou sem ack.
                logger.LogInformation("API desligando: evento {EventId} volta para a fila", message.EventId);
            }
            catch (Exception exception)
            {
                // Erro tipo 2: falha passageira (o banco caiu, um timeout). Pode dar certo daqui a pouco.
                logger.LogWarning(exception, "Falha ao processar o evento {EventId} (entrega {Delivery} de {Max})",
                    message.EventId, DeliveryNumber(delivery), MaxDeliveries);

                await Task.Delay(RetryDelay); // respira antes de tentar de novo
                // requeue: true = volta para a fila. Na 5ª entrega, o RabbitMQ manda para a dead letter.
                // Com o Inbox, reprocessar é seguro: se o efeito já tivesse entrado, viraria "repetida".
                await channel.BasicNackAsync(delivery.DeliveryTag, multiple: false, requeue: true);
            }
        };

        // autoAck: false = a mensagem só sai da fila quando a gente der o ack lá em cima.
        await channel.BasicConsumeAsync(QueueName, autoAck: false, consumer: consumer, cancellationToken: stoppingToken);
    }

    // Devolve null se o corpo não for um UserRegistered de verdade (texto solto, JSON sem os ids...).
    private static UserRegisteredIntegrationEventV1? TryDeserialize(ReadOnlyMemory<byte> body)
    {
        try
        {
            var message = JsonSerializer.Deserialize<UserRegisteredIntegrationEventV1>(body.Span, JsonSerializerOptions.Web);
            return message is null || message.EventId == Guid.Empty || message.UserId == Guid.Empty ? null : message;
        }
        catch (JsonException) // não é JSON, ou um campo veio com o tipo errado
        {
            return null;
        }
    }

    // A fila quorum anota no cabeçalho "x-delivery-count" quantas vezes a mensagem já voltou.
    // Na primeira entrega o cabeçalho nem existe: é a entrega 1. Serve só para o log.
    private static long DeliveryNumber(BasicDeliverEventArgs delivery) =>
        delivery.BasicProperties.Headers?.TryGetValue("x-delivery-count", out var count) == true
            ? Convert.ToInt64(count) + 1
            : 1;

    public override void Dispose()
    {
        _channel?.Dispose(); // fecha o canal quando a API desliga
        base.Dispose();
    }
}

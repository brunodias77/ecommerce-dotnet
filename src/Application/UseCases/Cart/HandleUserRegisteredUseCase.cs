using Application.Common;
using Application.Events;
using Application.Services;
using Domain.Common;

namespace Application.UseCases.Cart;

public sealed record HandleUserRegisteredInput(Guid EventId, Guid UserId);

// AlreadyProcessed = true quando a mensagem é repetida e foi ignorada.
public sealed record HandleUserRegisteredOutput(bool AlreadyProcessed);

// O que o módulo Cart faz quando um usuário se cadastra. Hoje só anota no Inbox; quando o Cart
// existir, é aqui que o carrinho vai ser aberto, na mesma transação da anotação.
public sealed class HandleUserRegisteredUseCase(IInboxService inbox, IUnitOfWork unitOfWork) : IUseCase<HandleUserRegisteredInput, Result<HandleUserRegisteredOutput>>
{
    private const string Consumer = "cart"; // o nome do módulo que está consumindo

    public async Task<Result<HandleUserRegisteredOutput>> ExecuteAsync(HandleUserRegisteredInput request, CancellationToken cancellationToken = default)
    {
        // 1 - Uma transacao so: a anotacao no inbox e o efeito (abrir carrinnho) entram juntos, ou nada entra
        await using var transction = await unitOfWork.BeginTransactionAsync(cancellationToken);
        // 2 - "Ja vi essa mensagem ?" se sim, e repetida: nao faz nada (e quem chamou da o ack mesmo assim).
        var firstTime = await inbox.TryRegisterAsync(Consumer, request.EventId, UserRegisteredIntegrationEventV1.RoutingKey, cancellationToken);
        
        if (!firstTime) return Result.Success(new HandleUserRegisteredOutput(AlreadyProcessed: true));
        
        // 3 - O efeito de verdade entra aqui quando o modulo cart existir.
        // carts.Add(Cart.Open(request.UserId, now));
        await unitOfWork.SaveChangesAsync(cancellationToken);
        await transction.CommitAsync(cancellationToken);
        return Result.Success(new HandleUserRegisteredOutput(AlreadyProcessed: false));
    }
}
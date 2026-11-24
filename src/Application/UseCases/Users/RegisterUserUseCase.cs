using Application.Common;
using Application.Events;
using Application.Repositories;
using Application.Services;
using Domain.Common;
using Domain.Users;
using Domain.Validations;

namespace Application.UseCases.Users;

// A senha entra no Input, mas nunca sai no Output.
public sealed record RegisterUserInput(string Username, string Email, string Password);

public sealed record RegisterUserOutput(Guid UserId, string Email);

// Caso de uso "cadastrar usuário" (TASK-001). Repare: nenhum using de Identity, EF Core ou Npgsql.
public sealed class RegisterUserUseCase(
    IIdentityService identityService,
    IProfileRepository profileRepository,
    INotificationPreferencesRepository notificationPreferencesRepository,
    IUnitOfWork unitOfWork,
    IEventPublisher eventPublisher,
    TimeProvider clock) : IUseCase<RegisterUserInput, Result<RegisterUserOutput>>
{
    public async Task<Result<RegisterUserOutput>> ExecuteAsync(RegisterUserInput request, CancellationToken cancellationToken = default)
    {
        // 1. Formato (nome de usuário, e-mail, senha preenchida), antes de tocar no banco.
        var notification = new Notification();
        new RegisterUserValidator(request.Username, request.Email, request.Password, notification).Validate();
        if (notification.HasErrors) return Result.Failure<RegisterUserOutput>(notification.Errors);

        var username = request.Username.Trim();
        var email = request.Email.Trim();
        var now = clock.GetUtcNow();

        // 2. Uma transação só: o login, a role, o perfil e as preferências entram juntos, ou nada entra.
        await using var transaction = await unitOfWork.BeginTransactionAsync(cancellationToken);

        // 3. Login + senha + role Customer. O Identity já grava sozinho, dentro da transação acima.
        var created = await identityService.CreateCustomerAsync(username, email, request.Password, now);
        if (created.IsFailure)
            return Result.Failure<RegisterUserOutput>(created.Errors); // sem Commit = nada fica gravado

        var userId = created.Value;
        // 4. Perfil e preferências: os repositórios anotam.
        profileRepository.Add(Profile.Create(userId, now));
        notificationPreferencesRepository.Add(NotificationPreferences.CreateDefault(userId, now));
        // 5. O aviso para o resto do sistema também só é anotado (Outbox): vira uma linha na tabela shared.outbox_messages, gravada JUNTO com o perfil. Quem envia ao RabbitMQ é o OutboxProcessor.
        await eventPublisher.PublishAsync(UserRegisteredIntegrationEventV1.RoutingKey, new UserRegisteredIntegrationEventV1(Guid.CreateVersion7(), userId, now));
        // 6. Um SaveChanges só grava perfil, preferências e o evento. O Commit confirma tudo, junto com o login que o Identity já tinha gravado.
        await unitOfWork.SaveChangesAsync(cancellationToken);
        await transaction.CommitAsync(cancellationToken);
        
        return Result.Success(new RegisterUserOutput(userId, email));
    }
}

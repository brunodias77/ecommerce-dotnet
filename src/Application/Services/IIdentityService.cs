using Domain.Common;

namespace Application.Services;

// O que o cadastro precisa do ASP.NET Identity, sem saber que é o Identity.
// Quem implementa é a Infrastructure (IdentityService), com o UserManager.
public interface IIdentityService
{
    // Cria o login (usuário + senha) já com a role Customer. Devolve o id do usuário novo,
    // ou os erros (senha fraca: 400; e-mail ou usuário repetido: 409).
    Task<Result<Guid>> CreateCustomerAsync(string username, string email, string password, DateTimeOffset createdAt);
}

using System.Text.Json;
using Application.Services;
using Domain.Common;
using Domain.Users;
using Domain.Validations;
using Infrastructure.Persistence;
using Microsoft.AspNetCore.Identity;
using Microsoft.EntityFrameworkCore;

namespace Infrastructure.Identity;

// A implementação do IIdentityService com o ASP.NET Identity. Tudo que é do Identity fica aqui:
// UserManager, ApplicationUser, IdentityError e a tradução dos erros dele para o UserErrors.
public sealed class IdentityService(UserManager<ApplicationUser> userManager) : IIdentityService
{
    public async Task<Result<Guid>> CreateCustomerAsync(string username, string email, string password, DateTimeOffset createdAt)
    {
        var user = new ApplicationUser
        {
            Id = Guid.CreateVersion7(), // o id nasce no C# (D2)
            UserName = username,
            Email = email,
            CreatedAt = createdAt
        };

        // O Identity confere a senha, faz o hash, confere duplicidade e faz o INSERT.
        IdentityResult created;
        try
        {
            created = await userManager.CreateAsync(user, password);
        }
        // Dois cadastros ao mesmo tempo: o índice único decide. Só estes dois índices viram 409.
        catch (DbUpdateException exception) when (exception.IsUniqueViolation("EmailIndex"))
        {
            return Result.Failure<Guid>(UserErrors.EmailTaken);
        }
        catch (DbUpdateException exception) when (exception.IsUniqueViolation("UserNameIndex"))
        {
            return Result.Failure<Guid>(UserErrors.UsernameTaken);
        }

        if (!created.Succeeded)
            return Result.Failure<Guid>(created.Errors.Select(ToError));

        // Role padrão. A role "Customer" foi inserida pela migration; se faltar, é bug nosso (500).
        var addedToRole = await userManager.AddToRoleAsync(user, ApplicationRole.Customer);
        if (!addedToRole.Succeeded)
            throw new InvalidOperationException($"Não foi possível dar a role {ApplicationRole.Customer} ao usuário.");

        return Result.Success(user.Id);
    }

    // Traduz o erro do Identity para o NOSSO erro, do catálogo UserErrors. O Identity só serve para
    // dizer QUAL regra falhou (pelo Code); mensagem, código e campo são sempre os nossos.
    private Error ToError(IdentityError error) => error.Code switch
    {
        nameof(IdentityErrorDescriber.DuplicateEmail) => UserErrors.EmailTaken,
        nameof(IdentityErrorDescriber.DuplicateUserName) => UserErrors.UsernameTaken,
        nameof(IdentityErrorDescriber.PasswordTooShort) => UserErrors.PasswordTooShort(userManager.Options.Password.RequiredLength),
        nameof(IdentityErrorDescriber.PasswordRequiresDigit) => UserErrors.PasswordRequiresDigit,
        nameof(IdentityErrorDescriber.PasswordRequiresLower) => UserErrors.PasswordRequiresLower,
        nameof(IdentityErrorDescriber.PasswordRequiresUpper) => UserErrors.PasswordRequiresUpper,

        // Qualquer outro não deveria acontecer no nosso fluxo (o RegisterUserValidator barra antes).
        // Se acontecer, vai com o texto do próprio Identity, para não esconder o problema.
        _ => Error.Validation(error.Description, "USER_" + JsonNamingPolicy.SnakeCaseUpper.ConvertName(error.Code))
    };
}

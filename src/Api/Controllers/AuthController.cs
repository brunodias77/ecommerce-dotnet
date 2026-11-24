using Application.UseCases;
using Application.UseCases.Users;
using Domain.Common;
using Microsoft.AspNetCore.Mvc;

namespace Api.Controllers;

[ApiController]
[Route("api/v1/auth")]
public sealed class AuthController(IUseCase<RegisterUserInput, Result<RegisterUserOutput>> registerUser) : ApiControllerBase
{
    // POST /api/v1/auth/register
    [HttpPost("register")]
    public async Task<IActionResult> Register(RegisterUserRequest request, CancellationToken cancellationToken)
    {
        var input = new RegisterUserInput(request.Username, request.Email, request.Password);
        var result = await registerUser.ExecuteAsync(input, cancellationToken);
        if (result.IsFailure)
            return Problem(result.Errors); // 400 (formato ou senha fraca) ou 409 (duplicado)

        // 201 com id e e-mail. Nada de token ou sessão: o cadastro não faz login.
        return StatusCode(StatusCodes.Status201Created, new RegisterUserResponse(result.Value.UserId, result.Value.Email));
    }
}

// O formato do JSON de entrada e de saída.
public sealed record RegisterUserRequest(string Username, string Email, string Password);

public sealed record RegisterUserResponse(Guid UserId, string Email);

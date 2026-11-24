using Microsoft.AspNetCore.Mvc;
using Domain.Validations;

namespace Api.Controllers;
// Base de todos os Controllers da API. Guarda o que todos precisam: traduzir os erros do domínio para Problem Details (RFC 9457, decisão D6).
public abstract class ApiControllerBase : ControllerBase
{
    // O dominio nao conhece HTTP: e aqui, na borda, que o ErrorType vira status code
    protected IActionResult Problem(IReadOnlyList<Error> errors)
    {
        var first = errors[0];
        var status = first.Type switch
        {
            ErrorType.Validation => StatusCodes.Status400BadRequest,
            ErrorType.NotFound => StatusCodes.Status404NotFound,
            ErrorType.Conflict => StatusCodes.Status409Conflict,
            _ => StatusCodes.Status500InternalServerError
        };
        
        // Validação pode ter vários erros: vão todos na lista "errors" (como no exemplo da seção 3 da RFC).
        if (first.Type == ErrorType.Validation)
        {
            return Problem(
                statusCode: status,
                title: "Um ou mais campos são inválidos.",
                extensions: new Dictionary<string, object?>
                {
                    ["errors"] = errors.Select(e => new
                    {
                        code = e.Code,
                        detail = e.Message,
                        pointer = e.Field is null ? null : $"#/{e.Field}" // JSON Pointer para o campo do corpo
                    })
                }
                );
        }
        
        // Os outros tipos têm um erro só: a mensagem vai em "detail" e o código numa extensão "code".
        return Problem(
            statusCode: status,
            detail: first.Message,
            extensions: new Dictionary<string, object?> { ["code"] = first.Code });
    }
}
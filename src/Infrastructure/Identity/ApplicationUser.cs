using Microsoft.AspNetCore.Identity;

namespace Infrastructure.Identity;

public sealed class ApplicationUser : IdentityUser<Guid>
{
    public DateTimeOffset CreatedAt { get; set; }
}

public sealed class ApplicationRole : IdentityRole<Guid>
{
    // Nome da role padrão de quem se cadastra. Constante para não espalhar o texto "Customer" pelo código.
    public const string Customer = "Customer";
}

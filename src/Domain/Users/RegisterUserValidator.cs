using System.Net.Mail;
using Domain.Validations;

namespace Domain.Users;

// As regras de formato do cadastro. A política de senha (tamanho, dígito...) fica com o Identity.
public sealed class RegisterUserValidator(string username, string email, string password, Notification notification)
    : Validator(notification)
{
    public override void Validate()
    {
        if (string.IsNullOrWhiteSpace(username))
            AddError(UserErrors.UsernameRequired);
        else if (username.Trim().Length is < 3 or > 50)
            AddError(UserErrors.UsernameLength);
        else if (!username.Trim().All(c => char.IsAsciiLetterOrDigit(c) || c is '.' or '_' or '-'))
            AddError(UserErrors.UsernameInvalid);

        if (string.IsNullOrWhiteSpace(email))
            AddError(UserErrors.EmailRequired);
        else if (email.Trim().Length > 256)
            AddError(UserErrors.EmailTooLong);
        // MailAddress é do próprio .NET. A 2ª parte barra "Nome <a@b.com>", que ele aceitaria.
        else if (!MailAddress.TryCreate(email.Trim(), out var address) || address.Address != email.Trim())
            AddError(UserErrors.EmailInvalid);

        if (string.IsNullOrEmpty(password))
            AddError(UserErrors.PasswordRequired);
    }
}

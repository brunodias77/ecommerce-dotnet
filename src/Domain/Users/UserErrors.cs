using Domain.Validations;

namespace Domain.Users;

// Todos os erros de usuário num lugar só. Cada erro (mensagem + código + campo) é escrito UMA vez;
// quem precisa dele usa daqui (ex.: UserErrors.EmailTaken), em vez de digitar o texto de novo.
// Código no padrão <ENTIDADE>_<CAMPO>_<PROBLEMA>.
public static class UserErrors
{
    // --- Formato (RegisterUserValidator) ---
    public static readonly Error UsernameRequired =
        Error.Validation("O nome de usuário é obrigatório.", "USER_USERNAME_REQUIRED", "username");

    public static readonly Error UsernameLength =
        Error.Validation("O nome de usuário deve ter entre 3 e 50 caracteres.", "USER_USERNAME_LENGTH", "username");

    public static readonly Error UsernameInvalid =
        Error.Validation("O nome de usuário só pode ter letras sem acento, números, ponto, _ e -.", "USER_USERNAME_INVALID", "username");

    public static readonly Error EmailRequired =
        Error.Validation("O e-mail é obrigatório.", "USER_EMAIL_REQUIRED", "email");

    public static readonly Error EmailTooLong =
        Error.Validation("O e-mail pode ter no máximo 256 caracteres.", "USER_EMAIL_TOO_LONG", "email");

    public static readonly Error EmailInvalid =
        Error.Validation("O e-mail não está num formato válido.", "USER_EMAIL_INVALID", "email");

    public static readonly Error PasswordRequired =
        Error.Validation("A senha é obrigatória.", "USER_PASSWORD_REQUIRED", "password");

    // --- Política de senha (quem confere é o Identity; o texto é nosso) ---
    // Método, e não campo, porque a mensagem depende do tamanho configurado.
    public static Error PasswordTooShort(int requiredLength) =>
        Error.Validation($"A senha deve ter pelo menos {requiredLength} caracteres.", "USER_PASSWORD_TOO_SHORT", "password");

    public static readonly Error PasswordRequiresDigit =
        Error.Validation("A senha deve ter pelo menos um número.", "USER_PASSWORD_REQUIRES_DIGIT", "password");

    public static readonly Error PasswordRequiresLower =
        Error.Validation("A senha deve ter pelo menos uma letra minúscula.", "USER_PASSWORD_REQUIRES_LOWER", "password");

    public static readonly Error PasswordRequiresUpper =
        Error.Validation("A senha deve ter pelo menos uma letra maiúscula.", "USER_PASSWORD_REQUIRES_UPPER", "password");

    // --- Conflito com o que já está salvo (409) ---
    public static readonly Error EmailTaken =
        Error.Conflict("Já existe uma conta com este e-mail.", "USER_EMAIL_TAKEN", "email");

    public static readonly Error UsernameTaken =
        Error.Conflict("Este nome de usuário já está em uso.", "USER_USERNAME_TAKEN", "username");
}

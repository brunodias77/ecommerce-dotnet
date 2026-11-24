namespace Domain.Validations;

public sealed record Error
{
    // Mensagem legível, ex.: "O preço não pode ser negativo".
    public string Message { get; }
    // Codigo estavel em UPPER_SNAKE_CASE, ex: "PRODUCT_NOT_FOUND"
    public string? Code { get; }
    // Campo da entrada ao qual o erro se refere, ex.: "price".
    public string? Field { get; }
    public ErrorType Type { get; }
    
    private Error(string message, string? code, string? field, ErrorType type)
    {
        Message = RequireText(message);
        Code = NormalizeCode(code);
        Field = Normalize(field);
        Type = type;
    }


    private static string RequireText(string message)
    {
        if (string.IsNullOrWhiteSpace(message)) throw new ArgumentException("A mensagem do erro não pode ser vazia.", nameof(message));
        return message.Trim();
    }

    private static string? Normalize(string? value) => string.IsNullOrWhiteSpace(value) ? null : value.Trim();

    private static string? NormalizeCode(string? code)
    {
        var normalized = Normalize(code);
        if (normalized is null) return null;
        // comeca com letra maiuscula e so tem A-Z, 0-9 e "_".
        var isUpperSnakeCase = char.IsAsciiLetterUpper(normalized[0]) && normalized.All(c => char.IsAsciiLetterUpper(c) || char.IsAsciiDigit(c) || c == '_');

        if (!isUpperSnakeCase)
        {
            // nameof(code) -> a exceção diz o nome certo do parâmetro ("code").
            throw new ArgumentException("O código deve estar em UPPER_SNAKE_CASE (ex.: PRODUCT_NOT_FOUND).", nameof(code));
        }
        return normalized;
    }
    
    public static Error Validation(string message, string? code = null, string? field = null) =>
        new(message, code, field, ErrorType.Validation);

    public static Error NotFound(string message, string? code = null, string? field = null) =>
        new(message, code, field, ErrorType.NotFound);

    public static Error Conflict(string message, string? code = null, string? field = null) =>
        new(message, code, field, ErrorType.Conflict);

    public static Error Failure(string message, string? code = null, string? field = null) =>
        new(message, code, field, ErrorType.Failure);

}


/// <summary>
/// Categoria do erro. O domínio não conhece HTTP: a API decide o status de cada uma
/// (Validation = 400, NotFound = 404, Conflict = 409, Failure = 500).
/// </summary>
public enum ErrorType
{
    /// <summary>Entrada inválida ou regra de negócio violada.</summary>
    Validation,

    /// <summary>O recurso procurado não existe.</summary>
    NotFound,

    /// <summary>A operação conflita com o estado atual (ex.: estoque já reservado).</summary>
    Conflict,

    /// <summary>Falha inesperada.</summary>
    Failure
}
using Domain.Validations;

namespace Domain.Common;

/// <summary>
/// Resultado de uma operação: sucesso, ou falha com um ou mais <see cref="Error"/>.
/// </summary>
public class Result
{
    protected Result(bool isSuccess, IReadOnlyList<Error> errors)
    {
        // Garante que o resultado nunca fique "meio sucesso, meio falha".
        if (isSuccess && errors.Count > 0)
            throw new InvalidOperationException("Um resultado de sucesso não pode conter erros.");

        if (!isSuccess && errors.Count == 0)
            throw new InvalidOperationException("Um resultado de falha deve conter ao menos um erro.");

        IsSuccess = isSuccess;
        Errors = errors;
    }

    public bool IsSuccess { get; }
    public bool IsFailure => !IsSuccess;
    public IReadOnlyList<Error> Errors { get; }

    // Sem valor (ex.: "pedido cancelado").
    public static Result Success() => new(true, []);
    public static Result Failure(Error error) => new(false, [error]);
    public static Result Failure(IEnumerable<Error> errors) => new(false, errors.ToArray());

    // Com valor (ex.: "produto criado" devolve o Product).
    public static Result<TValue> Success<TValue>(TValue value) => new(true, value, []);
    public static Result<TValue> Failure<TValue>(Error error) => new(false, default, [error]);
    public static Result<TValue> Failure<TValue>(IEnumerable<Error> errors) => new(false, default, errors.ToArray());
}

/// <summary>
/// Resultado que carrega um valor quando dá certo. Crie com <c>Result.Success(valor)</c>
/// ou <c>Result.Failure&lt;T&gt;(erros)</c>.
/// </summary>
public sealed class Result<TValue> : Result
{
    private readonly TValue? _value;

    internal Result(bool isSuccess, TValue? value, IReadOnlyList<Error> errors)
        : base(isSuccess, errors)
    {
        _value = value;
    }

    // Ler o valor de uma falha é bug de quem chamou: falha alto em vez de devolver null.
    public TValue Value =>
        IsSuccess ? _value! : throw new InvalidOperationException("Um resultado de falha não possui valor.");
}

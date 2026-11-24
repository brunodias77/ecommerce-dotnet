using Domain.Common;

namespace Domain.Validations;

/// <summary>
/// Junta vários erros antes de responder (Notification Pattern).
/// Como um professor que corrige a prova inteira e devolve com todos os erros
/// marcados, em vez de parar no primeiro.
/// </summary>
public class Notification
{
    private readonly List<Error> _errors = [];
    public IReadOnlyCollection<Error> Errors => _errors.AsReadOnly();
    public bool HasErrors => _errors.Count > 0;

    public void Append(Error error)
    {
        ArgumentNullException.ThrowIfNull(error);
        _errors.Add(error);
    }
    
    // Sem erros vira sucesso; com erros vira falha;
    public Result ToResult() => HasErrors ? Result.Failure(Errors) : Result.Success();
    public Result<TValue> ToResult<TValue>(TValue value) => HasErrors ? Result.Failure<TValue>(Errors) : Result.Success<TValue>(value);
}

/// <summary>
/// Base dos validadores: cada regra anota o erro na <see cref="Notification"/>
/// em vez de lançar exceção.
/// </summary>
public abstract class Validator
{
    private readonly Notification _notification;
        
    protected Validator(Notification notification)
    {
        ArgumentNullException.ThrowIfNull(notification);
        _notification = notification;
    }
    
    public abstract void Validate();
    // Recebe um erro pronto, de um catálogo como o UserErrors. Assim a mensagem e o código
    // ficam escritos num lugar só, e não espalhados pelos validadores.
    protected void AddError(Error error) => _notification.Append(error);

}
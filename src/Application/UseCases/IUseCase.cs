namespace Application.UseCases;

// O formato de todo caso de uso: recebe um "Input", devolve uma resposta.
// Nos nossos casos de uso, a resposta é sempre um Result<...Output>: ou deu certo, ou a lista de erros.
public interface IUseCase<in TRequest, TResponse>
{
    Task<TResponse> ExecuteAsync(TRequest request, CancellationToken cancellationToken = default);
}

namespace Domain.Common;

/// <summary>
/// Um EVENTO DE DOMINIO: "algo importante aconteceu aqui dentro do meu sistema".
///
/// Exemplos: UsuarioCriado, PedidoPago, ProdutoEsgotado.
///
/// DUAS REGRAS QUE AJUDAM A NAO ERRAR:
///
/// 1. O nome é sempre NO PASSADO ("Criado", "Pago"). Evento nao é ordem, é
///    aviso: já aconteceu, nao dá pra desfazer nem recusar.
///
/// 2. Ele vive DENTRO da sua aplicaçao. Ninguem de fora vê. É diferente do
///    evento de integraçao (mais pra frente), que é o que a gente publica pro
///    mundo externo - esse ai vira contrato com outros times.
///
/// Por que isso existe? Pra desacoplar. Quando o usuario é criado, o codigo que
/// cria o usuario NAO precisa saber que alguem quer mandar e-mail de boas-vindas,
/// criar carrinho e avisar o CRM. Ele só anuncia "criei um usuario" e segue a vida.
/// </summary>
public interface IDomainEvent
{
    /// <summary>Identificador unico deste evento. Vai ser importante na Inbox.</summary>
    Guid EventId { get; }

    /// <summary>Quando o fato aconteceu.</summary>
    DateTimeOffset OccurredOn { get; }
}
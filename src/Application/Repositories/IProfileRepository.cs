using Domain.Users;

namespace Application.Repositories;

public interface IProfileRepository
{
    void Add(Profile profile); // só anota; quem grava é o IUnitOfWork.SaveChangesAsync
}

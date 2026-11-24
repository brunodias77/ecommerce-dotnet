using Domain.Users;

namespace Application.Repositories;

public interface INotificationPreferencesRepository
{
    void Add(NotificationPreferences preferences); // só anota; quem grava é o IUnitOfWork.SaveChangesAsync
}

using Application.Repositories;
using Domain.Users;

namespace Infrastructure.Persistence.Repositories;

public sealed class NotificationPreferencesRepository(ApplicationDbContext db) : INotificationPreferencesRepository
{
    public void Add(NotificationPreferences preferences) => db.NotificationPreferences.Add(preferences);
}

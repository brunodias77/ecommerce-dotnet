using Application.Repositories;
using Domain.Users;

namespace Infrastructure.Persistence.Repositories;

public sealed class ProfileRepository(ApplicationDbContext db) : IProfileRepository
{
    public void Add(Profile profile) => db.Profiles.Add(profile);
}

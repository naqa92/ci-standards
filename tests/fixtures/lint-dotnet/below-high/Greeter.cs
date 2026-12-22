namespace Fixture;

// lint-dotnet fixture locked to a low advisory (NuGet.Packaging 6.8.1) and a moderate one (System.IdentityModel.Tokens.Jwt 7.0.3).
public static class Greeter
{
    public static string Greet(string name) => $"hello {name}";
}

using Newtonsoft.Json;

namespace Fixture;

// lint-dotnet fixture without findings.
public static class Greeter
{
    public static string Greet(string name) => JsonConvert.SerializeObject($"hello {name}");
}

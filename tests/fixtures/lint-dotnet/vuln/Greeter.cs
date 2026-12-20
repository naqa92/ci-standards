using Newtonsoft.Json;

namespace Fixture;

// lint-dotnet fixture locked to Newtonsoft.Json 12.0.1 (GHSA-5crp-9r3c-p9vr).
public static class Greeter
{
    public static string Greet(string name) => JsonConvert.SerializeObject($"hello {name}");
}

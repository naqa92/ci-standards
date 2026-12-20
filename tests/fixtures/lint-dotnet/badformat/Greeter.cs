using Newtonsoft.Json;

namespace Fixture;

// lint-dotnet fixture whose indentation dotnet format rewrites.
public static class Greeter
{
      public static string Greet(string name) => JsonConvert.SerializeObject($"hello {name}");
}

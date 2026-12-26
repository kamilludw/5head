using System.Text;
using System.Text.Json;

if (args is not [var path, ..])
{
    Console.Error.WriteLine("usage: cli-validate <file>");
    return 1;
}
try
{
    using var config = JsonDocument.Parse(File.ReadAllBytes(path));
    var report = Validator.Validate(config.RootElement);
    // Console.Out flushes every 256 characters.
    using var output = Console.OpenStandardOutput();
    output.Write(Encoding.UTF8.GetBytes(report));
    return 0;
}
catch (Exception e) when (e is IOException or UnauthorizedAccessException or JsonException)
{
    Console.Error.WriteLine(e.Message);
    return 1;
}

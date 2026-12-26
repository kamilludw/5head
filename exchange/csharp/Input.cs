using System.Globalization;
using System.Text.Json;
using System.Text.Json.Serialization.Metadata;
using System.Text.RegularExpressions;

namespace FiveHead.Exchange;

/// <summary>Reads and checks what clients send.</summary>
internal static partial class Input
{
    public static int? ParseId(string text) => Id.IsMatch(text) ? int.Parse(text, CultureInfo.InvariantCulture) : null;

    public static int PathId(string text) => ParseId(text) ?? throw ApiException.NotFound();

    public static int QueryNumber(string? text, int fallback, int low, int high)
    {
        if (text is null) return fallback;
        if (!Digits.IsMatch(text)) throw ApiException.BadRequest();
        var number = int.Parse(text, CultureInfo.InvariantCulture);
        return number >= low && number <= high ? number : throw ApiException.BadRequest();
    }

    public static bool IsUserName(string text) => UserName.IsMatch(text);

    public static bool IsOutcome(string text) => text is "yes" or "no";

    public static async Task<T> ReadAsync<T>(this HttpRequest request, JsonTypeInfo<T> type, CancellationToken cancellationToken)
        where T : class
    {
        try
        {
            return await JsonSerializer.DeserializeAsync(request.Body, type, cancellationToken) ?? throw ApiException.BadRequest();
        }
        catch (Exception error) when (error is JsonException or IOException)
        {
            throw ApiException.BadRequest();
        }
    }

    [GeneratedRegex(@"^[1-9][0-9]{0,8}\z")]
    private static partial Regex Id { get; }

    [GeneratedRegex(@"^[0-9]{1,9}\z")]
    private static partial Regex Digits { get; }

    [GeneratedRegex(@"^[a-z0-9_-]{1,40}\z")]
    private static partial Regex UserName { get; }
}

using System.Globalization;
using System.Text.Json;

internal sealed record Finding(string Path, string Message);

/// <summary>Reads values out of generic JSON. A value that is missing or wrong is reported and comes back as null.</summary>
internal sealed class Reader
{
    public List<Finding> Errors { get; } = [];
    public List<Finding> Warnings { get; } = [];

    public void Error(string path, string message) => Errors.Add(new Finding(path, message));

    public void Warn(string path, string message) => Warnings.Add(new Finding(path, message));

    public JsonElement? Object(JsonElement? value, string path, string[] properties)
    {
        if (value is not { ValueKind: JsonValueKind.Object } found)
        {
            Error(path, "must be an object");
            return null;
        }
        foreach (var property in found.EnumerateObject())
        {
            if (!properties.Contains(property.Name)) Warn($"{path}.{property.Name}", "is not a known property");
        }
        return found;
    }

    public long? Integer(JsonElement? parent, string key, string path, long min, long max)
    {
        path = $"{path}.{key}";
        switch (Get(parent, key))
        {
            case null:
                Error(path, "is missing");
                return null;
            case { ValueKind: JsonValueKind.Number } value when double.IsInteger(value.GetDouble()):
                var number = (long)value.GetDouble();
                if (number >= min && number <= max) return number;
                Error(path, $"must be from {min} to {max}, not {number}");
                return null;
            default:
                Error(path, "must be a whole number");
                return null;
        }
    }

    public string? Text(JsonElement? parent, string key, string path)
    {
        path = $"{path}.{key}";
        switch (Get(parent, key))
        {
            case null:
                Error(path, "is missing");
                return null;
            case { ValueKind: JsonValueKind.String } value when value.GetString() is { Length: > 0 } text:
                return text;
            default:
                Error(path, "must be a text that is not empty");
                return null;
        }
    }

    /// <summary>An id that is not in <paramref name="taken"/> yet; it is added.</summary>
    public string? Id(JsonElement parent, string path, HashSet<string> taken)
    {
        if (Text(parent, "id", path) is not { } id) return null;
        if (!id.All(c => char.IsAsciiLetterLower(c) || char.IsAsciiDigit(c) || c == '-'))
        {
            Error($"{path}.id", "may only have a-z, 0-9 and hyphens");
            return null;
        }
        if (!taken.Add(id)) Error($"{path}.id", $"\"{id}\" is taken");
        return id;
    }

    public DateOnly? Date(JsonElement parent, string key, string path)
    {
        if (Text(parent, key, path) is not { } text) return null;
        if (DateOnly.TryParseExact(text, "yyyy-MM-dd", CultureInfo.InvariantCulture, DateTimeStyles.None, out var date)) return date;
        Error($"{path}.{key}", $"\"{text}\" is not a date");
        return null;
    }

    public IEnumerable<JsonElement> List(JsonElement? parent, string key, string path)
    {
        var value = Get(parent, key);
        if (value is { ValueKind: JsonValueKind.Array } list && list.GetArrayLength() > 0) return list.EnumerateArray();
        Error($"{path}.{key}", value is null ? "is missing" : "must be a list that is not empty");
        return [];
    }

    /// <summary>The entries of a list that <paramref name="isKnown"/> accepts, without repeats.</summary>
    public List<string> Names(JsonElement parent, string key, string path, Predicate<string> isKnown)
    {
        var names = new List<string>();
        foreach (var (i, value) in List(parent, key, path).Index())
        {
            var at = $"{path}.{key}[{i}]";
            if (value.ValueKind != JsonValueKind.String || value.GetString() is not { } name) Error(at, "must be a text");
            else if (!isKnown(name)) Error(at, $"\"{name}\" is unknown");
            else if (names.Contains(name)) Error(at, $"\"{name}\" is there twice");
            else names.Add(name);
        }
        return names;
    }

    /// <summary>Without a parent every property is missing.</summary>
    public static JsonElement? Get(JsonElement? parent, string key) =>
        parent is { } found && found.TryGetProperty(key, out var value) ? value : null;
}

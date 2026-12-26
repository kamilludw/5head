using System.Text;
using FiveHead;

const int TextCount = 5;
const int CodeWidth = 8;
const int NameWidth = 32;

string[] messageWords = [.. Export.AsciiWords, .. Export.LatinWords];
string[] replacements = ["big", "très", "evening", "🌙", "x", "fjord"];
var texts = Enumerable.Range(1, TextCount).Select(seed => Export.MakeText(new Rng((uint)seed))).ToArray();

Bench.Run(args, i =>
{
    var rng = new Rng((uint)i);
    var text = texts[rng.Below(TextCount)];
    var word = Export.Pick(rng, messageWords);
    var replacement = Export.Pick(rng, replacements);
    var limit = 30 + rng.Below(60);

    var messagesWithWord = 0;
    var rows = new List<Row>();
    foreach (var line in text.Split('\n'))
    {
        if (line.Split(';', StringSplitOptions.TrimEntries) is not [var rawCode, var rawName, var place, var message, var rawTags])
            throw new FormatException("a line has five fields");
        var code = rawCode[4..].PadLeft(CodeWidth, '0');
        var name = TitleCase(rawName).PadRight(NameWidth);
        var comma = place.IndexOf(',');
        var region = place[(comma + 1)..].Trim();
        if (message.Contains(word)) messagesWithWord++;
        var tidied = TidyMessage(message, word, replacement, limit);
        var tags = string.Join('|', rawTags.Split(',', StringSplitOptions.TrimEntries));
        rows.Add(new Row(place[..comma], region, code, $"{code};{name};{tidied};{tags}"));
    }

    var output = new List<string>();
    var (lastCity, lastRegion) = ("", "");
    foreach (var row in rows.OrderBy(row => row.City, StringComparer.Ordinal).ThenBy(row => row.Region, StringComparer.Ordinal).ThenBy(row => row.Code, StringComparer.Ordinal))
    {
        if (row.City != lastCity || row.Region != lastRegion)
        {
            (lastCity, lastRegion) = (row.City, row.Region);
            output.Add($"# {row.Region}/{row.City}");
        }
        output.Add(row.Text);
    }

    var hash = new Hash();
    hash.AddInt(text.AsSpan().Count(word));
    hash.AddInt(messagesWithWord);
    var bytes = Encoding.UTF8.GetBytes(string.Join('\n', output));
    if (i % 8 == 7) hash.AddBytes(bytes);
    else hash.AddInt(bytes.Length);
    return hash.Value;
});

// Only ASCII letters change.
static string TitleCase(string text)
{
    var cased = text.ToCharArray();
    var startsWord = true;
    for (var i = 0; i < cased.Length; i++)
    {
        var c = cased[i];
        if (char.IsAsciiLetter(c)) cased[i] = startsWord ? char.ToUpperInvariant(c) : char.ToLowerInvariant(c);
        startsWord = c == ' ';
    }
    return new string(cased);
}

static string TidyMessage(string message, string word, string replacement, int limit)
{
    var words = message.Replace(word, replacement).Split(' ', StringSplitOptions.RemoveEmptyEntries);
    Array.Reverse(words);
    return Truncate(string.Join(' ', words), limit);
}

// The limit is in code points.
static string Truncate(string text, int limit)
{
    var count = 0;
    var end = 0;
    foreach (var rune in text.EnumerateRunes())
    {
        if (count == limit) return text[..end] + "…";
        count++;
        end += rune.Utf16SequenceLength;
    }
    return text;
}

internal sealed record Row(string City, string Region, string Code, string Text);

/// <summary>The messy text that comes in.</summary>
internal static class Export
{
    private const int Lines = 8000;

    public static readonly string[] AsciiWords = [
        "the", "screen", "shows", "new", "offers", "every", "morning", "and", "news", "at", "night", "before", "trains", "leave",
        "for", "city", "centre", "with", "fresh", "coffee", "near", "platform", "open", "until", "late", "weekend", "tickets",
        "from", "today", "only",
    ];
    public static readonly string[] LatinWords = ["café", "crème", "brûlée", "smørrebrød", "naïve", "garçon", "señor", "für", "grün", "größe", "dès", "à"];

    private static readonly string[] NameWords = [
        "HARBOUR", "station", "mARKET", "café", "Straße", "été", "garden", "QUEEN", "north", "bRidge", "Ærø", "MILL",
        "señora", "church", "KÖNIG", "arcade", "über", "terminal", "EAST", "øst", "platform", "Tower", "lÅNG", "exit",
    ];
    private static readonly string[] Cities = ["Barcor", "Dunel", "Fengar", "Holing", "Jorkir", "Lunmar", "Noros", "Pelquin", "Rossund", "Torul", "Verwick", "Yarzel"];
    private static readonly string[] Regions = ["North", "East", "South", "West", "Central", "Coast", "Hills", "Islands"];
    private static readonly string[] Emoji = ["🎉", "🚆", "☕", "🎬", "🍕", "👍🏽"];
    private static readonly string[] Tags = ["24h", "indoor", "outdoor", "transit", "premium", "food", "night", "tourist", "corner", "roadside"];

    public static string MakeText(Rng rng) => string.Join('\n', Enumerable.Range(0, Lines).Select(n => MakeLine(rng, n)));

    public static string Pick(Rng rng, string[] words) => words[rng.Below(words.Length)];

    private static IEnumerable<string> PickMany(Rng rng, string[] words, int count) => Enumerable.Range(0, count).Select(_ => Pick(rng, words));

    private static string MakeLine(Rng rng, int n)
    {
        var code = $"SCR-{n * 7 + rng.Below(7)}";
        var name = string.Join(' ', PickMany(rng, NameWords, 2 + rng.Below(4)));
        var place = $"{Pick(rng, Cities)}, {Pick(rng, Regions)}";
        var message = MakeMessage(rng);
        var tags = string.Join(", ", PickMany(rng, Tags, rng.Below(6)));
        string[] fields = [code, name, place, message, tags];
        return string.Join(';', fields.Select(field => Spaces(rng) + field + Spaces(rng)));
    }

    private static string Spaces(Rng rng) => new(' ', rng.Below(3));

    private static string MakeMessage(Rng rng)
    {
        var message = new StringBuilder();
        var count = 10 + rng.Below(12);
        for (var n = 0; n < count; n++)
        {
            var words = rng.Below(12) switch
            {
                0 => Emoji,
                <= 3 => LatinWords,
                _ => AsciiWords,
            };
            message.Append(Pick(rng, words)).Append(rng.Below(6) == 0 ? "  " : " ");
        }
        return message.ToString().TrimEnd();
    }
}

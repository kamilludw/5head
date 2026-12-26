using System.Text;
using System.Text.RegularExpressions;
using FiveHead;

const int TextBytes = 20_000_000;
const int Threads = 4;
const int PartBytes = 4_000_000;
const int Top = 1000;

var text = Prose.Make(new Rng(1), TextBytes);

Bench.Run(args, i =>
{
    var start = new Rng((uint)i).Below(TextBytes - Threads * PartBytes + 1);
    var counting = Enumerable.Range(0, Threads).Select(t =>
    {
        var from = FindCut(text, start + t * PartBytes);
        var to = FindCut(text, start + (t + 1) * PartBytes);
        return Task.Run(() => CountWords(text.AsSpan(from..to)));
    });
    var parts = Task.WhenAll(counting).Result;

    var totals = new Dictionary<string, int>();
    var words = 0;
    foreach (var (word, count) in parts.SelectMany(counts => counts))
    {
        totals[word] = totals.GetValueOrDefault(word) + count;
        words += count;
    }
    var ranked = totals.ToList();
    ranked.Sort((a, b) => a.Value != b.Value ? b.Value.CompareTo(a.Value) : string.CompareOrdinal(a.Key, b.Key));

    var hash = new Hash();
    hash.AddInt(words);
    hash.AddInt(ranked.Count);
    foreach (var (word, count) in ranked.Take(Top))
    {
        hash.AddString(word);
        hash.AddInt(count);
    }
    return hash.Value;
});

// The first place from `at` on that is not inside a word.
static int FindCut(byte[] text, int at)
{
    while (at < text.Length && char.IsAsciiLetter((char)text[at])) at++;
    return at;
}

static Dictionary<string, int> CountWords(ReadOnlySpan<byte> part)
{
    var counts = new Dictionary<string, int>();
    // Looks a word up without making a string of it first.
    var bySlice = counts.GetAlternateLookup<ReadOnlySpan<char>>();
    var text = Encoding.ASCII.GetString(part).ToLowerInvariant();
    foreach (var match in Prose.Word.EnumerateMatches(text))
    {
        var word = text.AsSpan(match.Index, match.Length);
        bySlice.TryGetValue(word, out var count);
        bySlice[word] = count + 1;
    }
    return counts;
}

internal static partial class Prose
{
    private const int Vocabulary = 100_000;
    private static readonly string[] Syllables = [
        "ba", "con", "de", "el", "fi", "gra", "ho", "in", "ju", "ker", "lo", "men",
        "na", "or", "pla", "que", "ri", "sta", "tion", "un", "ver", "wi", "yo", "zen"];

    [GeneratedRegex("[a-z]+")]
    public static partial Regex Word { get; }

    public static byte[] Make(Rng rng, int length)
    {
        var vocabulary = new string[Vocabulary];
        for (var n = 0; n < vocabulary.Length; n++) vocabulary[n] = MakeWord(rng);

        var text = new StringBuilder();
        var startsSentence = true;
        while (text.Length < length)
        {
            var u = rng.Float();
            var word = vocabulary[(int)(u * u * u * Vocabulary)];
            var isCapitalised = startsSentence || rng.Below(20) == 0;
            text.Append(isCapitalised ? char.ToUpperInvariant(word[0]) : word[0]).Append(word, 1, word.Length - 1);
            var next = rng.Below(16);
            startsSentence = next == 1;
            text.Append(next switch
            {
                0 => ", ",
                1 => ". ",
                2 => "-",
                3 => "\n",
                4 => $" {rng.Below(1000)} ",
                _ => " ",
            });
        }
        return Encoding.ASCII.GetBytes(text.ToString());
    }

    private static string MakeWord(Rng rng)
    {
        var syllables = new string[1 + rng.Below(4)];
        for (var n = 0; n < syllables.Length; n++) syllables[n] = Syllables[rng.Below(24)];
        return string.Concat(syllables);
    }
}

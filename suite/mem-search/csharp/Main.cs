using System.Text;
using FiveHead;

const int LiveCount = 20_000;

var words = Texts.MakeWords(new Rng(1));
var textRng = new Rng(2);
var texts = new string[30_000];
for (var t = 0; t < texts.Length; t++) texts[t] = Texts.Make(textRng, words, 20 + textRng.Below(80));
var index = new SearchIndex();
var live = Enumerable.Range(0, LiveCount).ToArray();
foreach (var doc in live) index.Add(doc, texts[doc]);
var nextDoc = LiveCount;

Bench.Run(args, i =>
{
    var rng = new Rng((uint)i + 10);
    var hash = new Hash();
    for (var n = 0; n < 100; n++)
    {
        var slot = rng.Below(LiveCount);
        var old = live[slot];
        index.Remove(old, texts[old % texts.Length]);
        index.Add(nextDoc, texts[nextDoc % texts.Length]);
        live[slot] = nextDoc++;
    }
    for (var n = 0; n < 60; n++)
    {
        var results = index.Search(Texts.Make(rng, words, 3), 10);
        hash.AddInt(results.Count);
        foreach (var (doc, score) in results)
        {
            hash.AddInt(doc);
            hash.AddFloat(score);
        }
    }
    hash.AddInt(index.TermCount);
    hash.AddInt(index.TotalLength);
    return hash.Value;
});

internal static class Texts
{
    private static readonly string[] Syllables = ["ba", "cor", "den", "el", "fi", "gra", "hu", "in", "jo", "kel", "li", "mon", "ne", "or", "pa", "qui", "ra", "sto", "ti", "ul", "ver", "wa", "xe", "zo"];
    private static readonly string[] Separators = [.. Enumerable.Repeat(" ", 13), ", ", ". ", "-"];

    public static string[] MakeWords(Rng rng)
    {
        var words = new string[20_000];
        for (var w = 0; w < words.Length; w++)
        {
            var word = new StringBuilder();
            for (var left = 2 + rng.Below(3); left > 0; left--) word.Append(Syllables[rng.Below(24)]);
            words[w] = word.ToString();
        }
        return words;
    }

    public static string Make(Rng rng, string[] words, int count)
    {
        var text = new StringBuilder();
        for (var n = 0; n < count; n++)
        {
            var u = rng.Float();
            var word = words[(int)(u * u * u * words.Length)];
            if (rng.Below(8) == 0) text.Append(char.ToUpperInvariant(word[0])).Append(word, 1, word.Length - 1);
            else text.Append(word);
            if (n < count - 1) text.Append(Separators[rng.Below(16)]);
        }
        return text.ToString();
    }
}

internal readonly record struct Posting(int Doc, int Count);

internal readonly record struct Result(int Doc, double Score) : IComparable<Result>
{
    /// <summary>The best result comes first.</summary>
    public int CompareTo(Result other) => Score != other.Score ? other.Score.CompareTo(Score) : Doc.CompareTo(other.Doc);
}

internal sealed class SearchIndex
{
    private const double K1 = 1.2;
    private const double B = 0.75;

    private static readonly Comparer<Posting> ByDoc = Comparer<Posting>.Create((a, b) => a.Doc.CompareTo(b.Doc));
    private static readonly Comparer<Result> WorstFirst = Comparer<Result>.Create((a, b) => b.CompareTo(a));

    private readonly Dictionary<string, List<Posting>> postings = [];
    private readonly Dictionary<int, int> lengths = [];

    public int TotalLength { get; private set; }
    public int TermCount => postings.Count;

    /// <summary><paramref name="doc"/> must be higher than any before it.</summary>
    public void Add(int doc, string text)
    {
        var length = 0;
        var counts = new Dictionary<string, int>();
        foreach (var token in Tokenise(text))
        {
            counts[token] = counts.GetValueOrDefault(token) + 1;
            length++;
        }
        foreach (var (term, count) in counts)
        {
            if (!postings.TryGetValue(term, out var list)) postings.Add(term, list = []);
            list.Add(new Posting(doc, count));
        }
        lengths.Add(doc, length);
        TotalLength += length;
    }

    /// <summary><paramref name="text"/> must be what the document was added with.</summary>
    public void Remove(int doc, string text)
    {
        foreach (var term in Tokenise(text).ToHashSet())
        {
            var list = postings[term];
            list.RemoveAt(list.BinarySearch(new Posting(doc, 0), ByDoc));
            if (list.Count == 0) postings.Remove(term);
        }
        lengths.Remove(doc, out var length);
        TotalLength -= length;
    }

    public List<Result> Search(string query, int limit)
    {
        double docCount = lengths.Count;
        var average = TotalLength / docCount;
        var scores = new Dictionary<int, double>();
        foreach (var term in Tokenise(query).Distinct())
        {
            if (!postings.TryGetValue(term, out var list)) continue;
            double df = list.Count;
            var idf = Maths.Ln(1 + (docCount - df + 0.5) / (df + 0.5));
            foreach (var (doc, count) in list)
            {
                var norm = K1 * (1 - B + B * lengths[doc] / average);
                scores[doc] = scores.GetValueOrDefault(doc) + idf * (count * (K1 + 1)) / (count + norm);
            }
        }
        return TakeBest(scores, limit);
    }

    private static List<Result> TakeBest(Dictionary<int, double> scores, int limit)
    {
        var top = new PriorityQueue<Result, Result>(limit, WorstFirst);
        foreach (var (doc, score) in scores)
        {
            var result = new Result(doc, score);
            if (top.Count < limit) top.Enqueue(result, result);
            else top.EnqueueDequeue(result, result);
        }
        var best = top.UnorderedItems.Select(item => item.Element).ToList();
        best.Sort();
        return best;
    }

    /// <summary>The runs of ASCII letters and digits, in lower case.</summary>
    private static IEnumerable<string> Tokenise(string text)
    {
        var lower = text.ToLowerInvariant();
        var start = 0;
        for (var at = 0; at <= lower.Length; at++)
        {
            if (at < lower.Length && char.IsAsciiLetterOrDigit(lower[at])) continue;
            if (at > start) yield return lower[start..at];
            start = at + 1;
        }
    }
}

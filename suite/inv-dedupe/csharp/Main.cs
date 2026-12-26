using FiveHead;

const int EntriesPerIteration = 20_000;

var feed = Feed.Make();

Bench.Run(args, i =>
{
    var rng = new Rng((uint)i);
    var first = rng.Below(feed.Count - EntriesPerIteration);
    var threshold = 0.55 + rng.Float() * 0.25;
    var listings = feed.Skip(first).Take(EntriesPerIteration).Select((entry, n) => Listing.Of(first + n + 1, entry)).ToArray();
    var hash = new Hash();
    Links.Find(listings, threshold).AddTo(hash, listings);
    return hash.Value;
});

internal sealed record Entry(string Name, double Lat, double Lon);

/// <summary>An entry made ready for comparison.</summary>
/// <param name="Trigrams">Sorted, without repeats.</param>
internal sealed record Listing(int Id, string Name, int[] Trigrams, double Lat, double Lon, double CosLat)
{
    private const double MaxMetres = 100;
    private const double MetresPerDegree = 111_195;
    private const double Radian = 0.017453292519943295;

    public static Listing Of(int id, Entry entry)
    {
        var name = Names.Normalise(entry.Name);
        return new Listing(id, name, Names.TrigramsOf(name), entry.Lat, entry.Lon, Maths.Cos(entry.Lat * Radian));
    }

    public bool IsNear(Listing other)
    {
        var dy = (Lat - other.Lat) * MetresPerDegree;
        var dx = (Lon - other.Lon) * MetresPerDegree * CosLat;
        return dx * dx + dy * dy <= MaxMetres * MaxMetres;
    }

    /// <summary>Shared trigrams over all.</summary>
    public double SimilarityTo(Listing other)
    {
        var (a, b) = (Trigrams, other.Trigrams);
        var (i, j, shared) = (0, 0, 0);
        while (i < a.Length && j < b.Length)
        {
            if (a[i] < b[j]) i++;
            else if (a[i] > b[j]) j++;
            else
            {
                shared++;
                i++;
                j++;
            }
        }
        return (double)shared / (a.Length + b.Length - shared);
    }
}

internal static class Names
{
    public static string Normalise(string name)
    {
        var folded = string.Create(name.Length, name.ToLowerInvariant(), (span, lower) =>
        {
            for (var n = 0; n < span.Length; n++) span[n] = Fold(lower[n]);
        });
        return string.Join(' ', folded.Split(' ', StringSplitOptions.RemoveEmptyEntries).Where(word => !IsNoise(word)).Select(SpellOut));
    }

    public static int[] TrigramsOf(string name)
    {
        var padded = $" {name} ";
        var trigrams = new int[name.Length];
        for (var n = 0; n < trigrams.Length; n++) trigrams[n] = (DigitOf(padded[n]) * 37 + DigitOf(padded[n + 1])) * 37 + DigitOf(padded[n + 2]);
        Array.Sort(trigrams);
        var count = 0;
        foreach (var trigram in trigrams)
        {
            if (count == 0 || trigram != trigrams[count - 1]) trigrams[count++] = trigram;
        }
        return trigrams[..count];
    }

    /// <summary>Of a lower-case character: a letter, a digit or a space.</summary>
    private static char Fold(char c) => c switch
    {
        (>= 'a' and <= 'z') or (>= '0' and <= '9') => c,
        'á' or 'à' or 'ä' or 'å' => 'a',
        'é' or 'è' or 'ë' => 'e',
        'ó' or 'ö' or 'ø' => 'o',
        'ú' or 'ü' => 'u',
        _ => ' ',
    };

    private static bool IsNoise(string word) => word is "the" or "screen" or "digital";

    private static string SpellOut(string word) => word switch
    {
        "st" or "str" => "street",
        "stn" => "station",
        "mkt" => "market",
        "brg" => "bridge",
        "cstl" => "castle",
        _ => word,
    };

    private static int DigitOf(char c) => c switch
    {
        ' ' => 0,
        >= 'a' => c - 'a' + 1,
        _ => c - '0' + 27,
    };
}

/// <summary>Union-find. The root of a cluster is its earliest member.</summary>
internal sealed class Clusters(int size)
{
    private readonly int[] parents = [.. Enumerable.Range(0, size)];

    public int RootOf(int member)
    {
        while (parents[member] != member)
        {
            parents[member] = parents[parents[member]];
            member = parents[member];
        }
        return member;
    }

    public void Join(int a, int b)
    {
        var (rootA, rootB) = (RootOf(a), RootOf(b));
        parents[Math.Max(rootA, rootB)] = Math.Min(rootA, rootB);
    }
}

internal sealed class Links(int size)
{
    private const double MinLat = 36;
    private const double MinLon = -10;
    private const double CellDegrees = 0.0025;
    private const int Columns = 16_000;

    private readonly Clusters clusters = new(size);
    private int compared;
    private int matched;
    private double totalSimilarity;

    public static Links Find(Listing[] listings, double threshold)
    {
        var links = new Links(listings.Length);
        var cells = new Dictionary<int, List<int>>();
        for (var n = 0; n < listings.Length; n++)
        {
            var listing = listings[n];
            var row = (int)Math.Floor((listing.Lat - MinLat) / CellDegrees);
            var column = (int)Math.Floor((listing.Lon - MinLon) / CellDegrees);
            for (var r = row - 1; r <= row + 1; r++)
            {
                for (var c = column - 1; c <= column + 1; c++)
                {
                    if (!cells.TryGetValue(r * Columns + c, out var neighbours)) continue;
                    foreach (var earlier in neighbours) links.Compare(listings, n, earlier, threshold);
                }
            }
            var key = row * Columns + column;
            if (!cells.TryGetValue(key, out var cell)) cells[key] = cell = [];
            cell.Add(n);
        }
        return links;
    }

    private void Compare(Listing[] listings, int n, int earlier, double threshold)
    {
        var (listing, other) = (listings[n], listings[earlier]);
        if (!listing.IsNear(other)) return;
        compared++;
        var similarity = listing.SimilarityTo(other);
        if (similarity < threshold) return;
        matched++;
        totalSimilarity += similarity;
        clusters.Join(n, earlier);
    }

    public void AddTo(Hash hash, Listing[] listings)
    {
        hash.AddInt(compared);
        hash.AddInt(matched);
        hash.AddFloat(totalSimilarity);

        var sizes = new int[listings.Length];
        var survivors = listings.ToArray();
        for (var n = 0; n < listings.Length; n++)
        {
            var root = clusters.RootOf(n);
            sizes[root]++;
            if (listings[n].Name.Length > survivors[root].Name.Length) survivors[root] = listings[n];
        }
        for (var root = 0; root < listings.Length; root++)
        {
            if (sizes[root] < 2) continue;
            hash.AddInt(listings[root].Id);
            hash.AddInt(sizes[root]);
            hash.AddInt(survivors[root].Id);
            hash.AddString(survivors[root].Name);
        }
    }
}

internal static class Feed
{
    private static readonly (string Long, string Short)[] ShortForms = [("Street", "St."), ("Street", "Str"), ("Station", "Stn"), ("Market", "Mkt"), ("Bridge", "Brg"), ("Castle", "Cstl")];
    private static readonly (char Plain, char Accented)[] Accents = [('a', 'å'), ('o', 'ø'), ('e', 'é'), ('u', 'ü')];

    /// <summary>The id of an entry is its position, counted from 1.</summary>
    public static List<Entry> Make()
    {
        var rng = new Rng(55);
        var feed = new List<Entry>();
        foreach (var screen in Pool.Make(20_000, 4))
        {
            feed.Add(new Entry($"{screen.Name}, {screen.City} {screen.Venue}", screen.Lat, screen.Lon));
            var copies = rng.Below(3) == 0 ? 1 + rng.Below(3) : 0;
            for (var n = 0; n < copies; n++)
            {
                feed.Add(new Entry(MessyName(rng, screen), screen.Lat + (rng.Float() - 0.5) * 0.0012, screen.Lon + (rng.Float() - 0.5) * 0.0012));
            }
        }
        for (var n = feed.Count - 1; n > 0; n--)
        {
            var other = rng.Below(n + 1);
            (feed[n], feed[other]) = (feed[other], feed[n]);
        }
        return feed;
    }

    private static string MessyName(Rng rng, Screen screen)
    {
        // A long form occurs at most once in a name.
        var (longForm, shortForm) = ShortForms[rng.Below(ShortForms.Length)];
        var shortened = screen.Name.Replace(longForm, shortForm, StringComparison.Ordinal);
        var name = rng.Below(3) switch
        {
            0 => $"{screen.Venue} {shortened} ({screen.City})",
            1 => $"{shortened}, {screen.City} - {screen.Venue}",
            _ => $"The {screen.Venue} screen, {shortened}, {screen.City}",
        };
        var accent = rng.Below(8);
        if (accent < Accents.Length) name = name.Replace(Accents[accent].Plain, Accents[accent].Accented);
        name = rng.Below(4) switch
        {
            0 => name.ToUpperInvariant(),
            1 => name.ToLowerInvariant(),
            _ => name,
        };
        var typo = rng.Below(4);
        var at = rng.Below(name.Length - 1);
        return typo switch
        {
            0 => $"{name[..at]}{name[at + 1]}{name[at]}{name[(at + 2)..]}",
            1 => name.Remove(at, 1),
            _ => name,
        };
    }
}

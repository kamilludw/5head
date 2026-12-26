using FiveHead;

const int NameCount = 100_000;
const int NamesToday = 2000;
const int Suggestions = 1000;
const int Lookups = 4000;

var names = Name.DrawMany(new Rng(1), 0, NameCount);
var index = new Trie(names);

Bench.Run(args, i =>
{
    var rng = new Rng((uint)i + 2);
    var hash = new Hash();
    var today = Name.DrawMany(rng, NameCount, NamesToday);
    var todayIndex = new Trie(today);

    for (var n = 0; n < Suggestions; n++)
    {
        var text = DrawText();
        var prefix = text[..Math.Min(1 + rng.Below(6), text.Length)];
        List<Name> found = [.. index.Suggest(prefix), .. todayIndex.Suggest(prefix)];
        found.Sort();
        HashNames(hash, found[..Math.Min(Trie.Limit, found.Count)]);
    }
    for (var n = 0; n < Lookups; n++)
    {
        var query = Misspell(rng, DrawText());
        if (rng.Below(4) == 0) query = Misspell(rng, query);
        List<Name> found = [.. index.Lookup(query), .. todayIndex.Lookup(query)];
        found.Sort();
        HashNames(hash, found);
    }
    return hash.Value;

    string DrawText() => rng.Below(8) == 0 ? today[rng.Below(NamesToday)].Text : names[rng.Below(NameCount)].Text;
});

static string Misspell(Rng rng, string text)
{
    var at = rng.Below(text.Length);
    var kind = rng.Below(3);
    var rest = kind < 2 ? text.Remove(at, 1) : text;
    return kind == 0 ? rest : rest.Insert(at, ((char)('a' + rng.Below(26))).ToString());
}

static void HashNames(Hash hash, List<Name> names)
{
    hash.AddInt(names.Count);
    foreach (var name in names) hash.AddInt(name.Id);
}

/// <summary>Sorts the best first: the heaviest, then the lowest id.</summary>
internal sealed record Name(int Id, string Text, int Weight) : IComparable<Name>
{
    private static readonly string[] Syllables = [
        "an", "bel", "cor", "dra", "el", "fim", "gor", "hal", "in", "jas", "kel", "lor",
        "mi", "nor", "ost", "pra", "quil", "ros", "sta", "tor", "um", "vel", "wes", "zan",
    ];

    public static Name[] DrawMany(Rng rng, int firstId, int count)
    {
        var names = new Name[count];
        for (var n = 0; n < count; n++) names[n] = Draw(rng, firstId + n);
        return names;
    }

    private static Name Draw(Rng rng, int id)
    {
        var text = string.Concat(Enumerable.Range(0, 3 + rng.Below(2)).Select(_ => Syllables[rng.Below(Syllables.Length)]));
        if (rng.Below(4) != 0) text += $" {1 + rng.Below(99)}";
        var u = rng.Float();
        return new Name(id, text, (int)(u * u * u * 1_000_000));
    }

    public int CompareTo(Name? other)
    {
        if (other is null) return -1;
        return Weight != other.Weight ? other.Weight.CompareTo(Weight) : Id.CompareTo(other.Id);
    }

    public bool IsBetterThan(Name? other) => CompareTo(other) < 0;
}

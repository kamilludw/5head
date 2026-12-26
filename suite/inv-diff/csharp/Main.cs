using System.Diagnostics;
using FiveHead;

var snapshots = Enumerable.Range(0, Snapshots.Nights).Select(Snapshots.Make).ToArray();

Bench.Run(args, i =>
{
    var rng = new Rng((uint)i);
    var night = rng.Below(Snapshots.Nights);
    var older = snapshots[night];
    var newer = snapshots[(night + 1 + rng.Below(Snapshots.Nights - 1)) % Snapshots.Nights];
    var patch = Patch.Between(older, newer);
    Prove(older, newer, patch);
    return HashPatch(patch);
});

static void Prove(List<Screen> older, List<Screen> newer, Patch patch)
{
    var result = patch.ApplyTo(older);
    var rest = Patch.Between(result, newer);
    if (!rest.IsEmpty || result.Count != newer.Count) throw new InvalidOperationException("the patch does not lead to the new snapshot");
}

static uint HashPatch(Patch patch)
{
    var hash = new Hash();
    hash.AddInt(patch.Removed.Count);
    foreach (var code in patch.Removed) hash.AddString(code);
    hash.AddInt(patch.Added.Count);
    foreach (var screen in patch.Added) hash.AddString(screen.Code);
    hash.AddInt(patch.Changed.Count);
    foreach (var (code, changes) in patch.Changed)
    {
        hash.AddString(code);
        foreach (var change in changes)
        {
            hash.AddInt((int)change.Field);
            HashValue(hash, change.From);
            HashValue(hash, change.To);
        }
    }
    return hash.Value;
}

static void HashValue(Hash hash, FieldValue value)
{
    switch (value)
    {
        case string text:
            hash.AddString(text);
            break;
        case int n:
            hash.AddFloat(n);
            break;
        case uint n:
            hash.AddFloat(n);
            break;
        case double x:
            hash.AddFloat(x);
            break;
        case string[] tags:
            hash.AddInt(tags.Length);
            foreach (var tag in tags) hash.AddString(tag);
            break;
    }
}

internal enum Field { Name, Country, City, Lat, Lon, Venue, Width, Height, FloorCents, WeeklyImpressions, OpenHour, CloseHour, BlockedCategories, Tags }

internal union FieldValue(string, int, uint, double, string[]);

internal sealed record Change(Field Field, FieldValue From, FieldValue To)
{
    public static List<Change> Between(Screen before, Screen after)
    {
        var changes = new List<Change>();
        if (before.Name != after.Name) changes.Add(new(Field.Name, before.Name, after.Name));
        if (before.Country != after.Country) changes.Add(new(Field.Country, before.Country, after.Country));
        if (before.City != after.City) changes.Add(new(Field.City, before.City, after.City));
        if (before.Lat != after.Lat) changes.Add(new(Field.Lat, before.Lat, after.Lat));
        if (before.Lon != after.Lon) changes.Add(new(Field.Lon, before.Lon, after.Lon));
        if (before.Venue != after.Venue) changes.Add(new(Field.Venue, before.Venue, after.Venue));
        if (before.Width != after.Width) changes.Add(new(Field.Width, before.Width, after.Width));
        if (before.Height != after.Height) changes.Add(new(Field.Height, before.Height, after.Height));
        if (before.FloorCents != after.FloorCents) changes.Add(new(Field.FloorCents, before.FloorCents, after.FloorCents));
        if (before.WeeklyImpressions != after.WeeklyImpressions) changes.Add(new(Field.WeeklyImpressions, before.WeeklyImpressions, after.WeeklyImpressions));
        if (before.OpenHour != after.OpenHour) changes.Add(new(Field.OpenHour, before.OpenHour, after.OpenHour));
        if (before.CloseHour != after.CloseHour) changes.Add(new(Field.CloseHour, before.CloseHour, after.CloseHour));
        if (before.BlockedCategories != after.BlockedCategories) changes.Add(new(Field.BlockedCategories, before.BlockedCategories, after.BlockedCategories));
        if (!before.Tags.SequenceEqual(after.Tags)) changes.Add(new(Field.Tags, before.Tags, after.Tags));
        return changes;
    }

    public Screen ApplyTo(Screen s) => (Field, To) switch
    {
        (Field.Name, string name) => s with { Name = name },
        (Field.Country, string country) => s with { Country = country },
        (Field.City, string city) => s with { City = city },
        (Field.Lat, double lat) => s with { Lat = lat },
        (Field.Lon, double lon) => s with { Lon = lon },
        (Field.Venue, string venue) => s with { Venue = venue },
        (Field.Width, int width) => s with { Width = width },
        (Field.Height, int height) => s with { Height = height },
        (Field.FloorCents, int floorCents) => s with { FloorCents = floorCents },
        (Field.WeeklyImpressions, int weeklyImpressions) => s with { WeeklyImpressions = weeklyImpressions },
        (Field.OpenHour, int openHour) => s with { OpenHour = openHour },
        (Field.CloseHour, int closeHour) => s with { CloseHour = closeHour },
        (Field.BlockedCategories, uint blockedCategories) => s with { BlockedCategories = blockedCategories },
        (Field.Tags, string[] tags) => s with { Tags = tags },
        _ => throw new UnreachableException($"{Field} cannot be {To}"),
    };
}

internal sealed record ScreenChange(string Code, List<Change> Changes);

internal sealed record Patch(List<string> Removed, List<Screen> Added, List<ScreenChange> Changed)
{
    public bool IsEmpty => Removed.Count == 0 && Added.Count == 0 && Changed.Count == 0;

    public static Patch Between(List<Screen> older, List<Screen> newer)
    {
        var before = older.ToDictionary(s => s.Code);
        var after = newer.ToDictionary(s => s.Code);
        var removed = older.Select(s => s.Code).Where(code => !after.ContainsKey(code)).ToList();
        var added = new List<Screen>();
        var changed = new List<ScreenChange>();
        foreach (var screen in newer)
        {
            if (!before.TryGetValue(screen.Code, out var old))
            {
                added.Add(screen);
                continue;
            }
            var changes = Change.Between(old, screen);
            if (changes.Count > 0) changed.Add(new ScreenChange(screen.Code, changes));
        }
        return new Patch(removed, added, changed);
    }

    public List<Screen> ApplyTo(List<Screen> older)
    {
        var removed = Removed.ToHashSet();
        var changed = Changed.ToDictionary(change => change.Code, change => change.Changes);
        var result = new List<Screen>();
        foreach (var screen in older)
        {
            if (removed.Contains(screen.Code)) continue;
            result.Add(changed.TryGetValue(screen.Code, out var changes) ? changes.Aggregate(screen, (s, change) => change.ApplyTo(s)) : screen);
        }
        result.AddRange(Added);
        return result;
    }
}

internal static class Snapshots
{
    public const int Nights = 8;
    private const int FirstNight = 20_000;
    private const int Joining = 400;

    public static List<Screen> Make(int night)
    {
        var pool = Pool.Make(FirstNight + Joining * (Nights - 1), 4);
        var screens = pool.Take(FirstNight).ToList();
        for (var n = 1; n <= night; n++)
        {
            var rng = new Rng((uint)(100 + n));
            screens.RemoveAll(_ => rng.Below(50) == 0);
            for (var i = 0; i < screens.Count; i++)
            {
                if (rng.Below(20) != 0) continue;
                var edits = 1 + rng.Below(3);
                for (var e = 0; e < edits; e++) screens[i] = Edit(screens[i], rng);
            }
            screens.AddRange(pool.AsSpan(FirstNight + Joining * (n - 1), Joining));
        }
        Shuffle(screens, new Rng((uint)(200 + night)));
        return screens;
    }

    private static Screen Edit(Screen s, Rng rng) => rng.Below(9) switch
    {
        0 => s with { FloorCents = 50 + rng.Below(1950) },
        1 => s with { WeeklyImpressions = 500 + rng.Below(400_000) },
        2 => s with { Name = $"{s.Name} {"ABCD"[rng.Below(4)]}" },
        3 => s with { Lat = s.Lat + (rng.Float() - 0.5) * 0.001, Lon = s.Lon + (rng.Float() - 0.5) * 0.001 },
        4 => s with { Venue = Pool.Venues[rng.Below(16)] },
        5 => s with { Width = s.Height, Height = s.Width },
        6 => s with { OpenHour = rng.Below(10), CloseHour = 20 + rng.Below(5) },
        7 => s with { Tags = s.Tags.Length > 2 ? s.Tags[1..] : [.. s.Tags, Pool.Tags[rng.Below(32)]] },
        _ => s with { BlockedCategories = s.BlockedCategories ^ 1u << rng.Below(24) },
    };

    private static void Shuffle(List<Screen> screens, Rng rng)
    {
        for (var i = screens.Count - 1; i > 0; i--)
        {
            var j = rng.Below(i + 1);
            (screens[i], screens[j]) = (screens[j], screens[i]);
        }
    }
}

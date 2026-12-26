using System.Globalization;
using FiveHead;

const int Expressions = 6_000;
const int Instants = 6;
const int Fires = 5;
const int LastInstant = 60_000_000;
const string DamageBy = "?x-/,*9 ";

Bench.Run(args, i =>
{
    var hash = new Hash();
    var rng = new Rng((uint)i);
    for (var n = 0; n < Expressions; n++)
    {
        var expression = DrawExpression(rng);
        try
        {
            HashFires(hash, rng, Schedule.Parse(expression));
        }
        catch (CronException e)
        {
            hash.AddInt((int)e.Error);
            hash.AddInt(e.Field);
        }
    }
    return hash.Value;
});

static void HashFires(Hash hash, Rng rng, Schedule schedule)
{
    for (var n = 0; n < Instants; n++)
    {
        int? minute = rng.Below(LastInstant);
        for (var fire = 0; fire < Fires && minute is { } after; fire++)
        {
            minute = schedule.NextFire(after);
            hash.AddInt(minute ?? 0);
        }
    }
}

static string DrawExpression(Rng rng)
{
    var text = string.Join(' ', Field.All.Select(field => DrawField(rng, field)));
    if (rng.Below(4) == 0) text = text.ToLowerInvariant();
    if (rng.Below(12) > 0) return text;
    var at = rng.Below(text.Length);
    return $"{text.AsSpan(0, at)}{DamageBy[rng.Below(DamageBy.Length)]}{text.AsSpan(at + 1)}";
}

static string DrawField(Rng rng, Field field)
{
    var kind = rng.Below(8);
    var named = rng.Below(2) == 0;
    return kind switch
    {
        < 3 => "*",
        3 => $"*/{2 + rng.Below(14)}",
        4 => $"{Write(DrawValue())}/{2 + rng.Below(6)}",
        _ => string.Join(',', Enumerable.Range(0, 1 + rng.Below(3)).Select(_ => DrawItem())),
    };

    int DrawValue() => field.Min + rng.Below(field.Max - field.Min + 1);

    string Write(int value) => named && value - field.Min < field.Names.Length ? field.Names[value - field.Min] : value.ToString(CultureInfo.InvariantCulture);

    string DrawItem()
    {
        var shape = rng.Below(4);
        var a = DrawValue();
        if (shape < 2) return Write(a);
        var b = DrawValue();
        var range = $"{Write(Math.Min(a, b))}-{Write(Math.Max(a, b))}";
        return shape == 2 ? range : $"{range}/{2 + rng.Below(6)}";
    }
}

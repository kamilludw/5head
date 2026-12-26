using FiveHead;

const int Events = 3000;

var inventory = new Inventory();

Bench.Run(args, i =>
{
    var rng = new Rng((uint)i);
    var hash = new Hash();
    var calendar = new Calendar(inventory);
    var holds = new List<Request>();
    for (var n = 0; n < Events; n++)
    {
        switch (rng.Below(10))
        {
            case < 5:
                var wanted = inventory.DrawRequest(rng);
                if (calendar.Hold(wanted) is { } conflict)
                {
                    hash.AddInt(1);
                    hash.AddInt(conflict.Screen);
                    hash.AddInt(conflict.Hour);
                }
                else
                {
                    holds.Add(wanted);
                    hash.AddInt(0);
                }
                break;
            case < 7:
                if (holds.Count == 0) break;
                var at = rng.Below(holds.Count);
                calendar.Release(holds[at]);
                holds[at] = holds[^1];
                holds.RemoveAt(holds.Count - 1);
                hash.AddInt(at);
                break;
            default:
                var answer = calendar.Query(inventory.DrawRequest(rng));
                hash.AddInt(answer.LowestFree);
                hash.AddInt(answer.FreeImpressions);
                hash.AddInt(answer.FreeImpressions >> 32);
                hash.AddInt(answer.FreeScreens);
                break;
        }
    }
    hash.AddInt(holds.Count);
    foreach (var free in calendar.FreeByScreen()) hash.AddInt(free);
    return hash.Value;
});

/// <summary>Hours of a day.</summary>
/// <param name="To">Exclusive.</param>
internal readonly record struct Hours(int From, int To)
{
    public int Count => To - From;
}

internal sealed record Request(ReadOnlyMemory<int> Screens, int[] Days, Hours Daypart, int Share);

internal readonly record struct Conflict(int Screen, int Hour);

internal readonly record struct Availability(int LowestFree, long FreeImpressions, int FreeScreens);

internal sealed class Inventory
{
    public const int ScreenCount = 3000;
    public const int DayCount = 42;
    public const int Week = 168;

    /// <summary>Bit 0 is Monday.</summary>
    private static readonly int[] Weekdays = [0b111_1111, 0b111_1111, 0b001_1111, 0b110_0000];
    private static readonly Hours[] Dayparts = [new(6, 10), new(10, 16), new(16, 20), new(20, 24), new(6, 20), new(0, 24)];

    private readonly Screen[] pool = Pool.Make(ScreenCount, 5);
    // Impressions, one row of a week per screen.
    private readonly int[] expected;
    private readonly int[][] byCountry;

    public Inventory()
    {
        expected = pool.SelectMany(Pool.HourlyImpressions).ToArray();
        byCountry = Pool.Countries.Select(country => Enumerable.Range(0, ScreenCount).Where(i => pool[i].Country == country).ToArray()).ToArray();
    }

    /// <summary>The hours of the daypart in which the screen is open; may be none.</summary>
    public Hours OpenHours(int screen, Hours daypart)
    {
        var from = Math.Max(daypart.From, pool[screen].OpenHour);
        return new Hours(from, Math.Max(from, Math.Min(daypart.To, pool[screen].CloseHour)));
    }

    public ReadOnlySpan<int> Expected(int screen, int day, Hours hours) => expected.AsSpan(screen * Week + day % 7 * 24 + hours.From, hours.Count);

    public Request DrawRequest(Rng rng)
    {
        var candidates = byCountry[rng.Below(12)];
        var count = Math.Min(20 + rng.Below(100), candidates.Length);
        var first = rng.Below(candidates.Length - count + 1);
        var firstDay = rng.Below(DayCount);
        var dayCount = 1 + rng.Below(Math.Min(28, DayCount - firstDay));
        var weekdays = Weekdays[rng.Below(4)];
        var days = Enumerable.Range(firstDay, dayCount).Where(day => (weekdays >> day % 7 & 1) == 1).ToArray();
        return new Request(candidates.AsMemory(first, count), days, Dayparts[rng.Below(6)], 5 * (1 + rng.Below(8)));
    }
}

internal sealed class Calendar
{
    private const int HourCount = Inventory.DayCount * 24;

    private readonly Inventory inventory;
    // Percent, one row of HourCount per screen.
    private readonly byte[] free = new byte[Inventory.ScreenCount * HourCount];

    public Calendar(Inventory inventory)
    {
        this.inventory = inventory;
        Array.Fill(free, (byte)100);
    }

    /// <summary>All or nothing: returns what is in the way, if anything.</summary>
    public Conflict? Hold(Request request)
    {
        if (FindConflict(request) is { } conflict) return conflict;
        Change(request, -request.Share);
        return null;
    }

    public void Release(Request request) => Change(request, request.Share);

    public Availability Query(Request request)
    {
        var lowestFree = 100;
        var weighted = 0L;
        var freeScreens = 0;
        foreach (var screen in request.Screens.Span)
        {
            var hours = inventory.OpenHours(screen, request.Daypart);
            var lowest = 100;
            foreach (var day in request.Days)
            {
                var shares = Free(screen, day, hours);
                var expected = inventory.Expected(screen, day, hours);
                for (var i = 0; i < shares.Length; i++)
                {
                    lowest = Math.Min(lowest, shares[i]);
                    weighted += (long)expected[i] * shares[i];
                }
            }
            lowestFree = Math.Min(lowestFree, lowest);
            if (lowest >= request.Share) freeScreens++;
        }
        return new Availability(lowestFree, weighted / 100, freeScreens);
    }

    public IEnumerable<int> FreeByScreen()
    {
        for (var start = 0; start < free.Length; start += HourCount)
        {
            var sum = 0;
            foreach (var share in free.AsSpan(start, HourCount)) sum += share;
            yield return sum;
        }
    }

    private Span<byte> Free(int screen, int day, Hours hours) => free.AsSpan(screen * HourCount + day * 24 + hours.From, hours.Count);

    private Conflict? FindConflict(Request request)
    {
        foreach (var screen in request.Screens.Span)
        {
            var hours = inventory.OpenHours(screen, request.Daypart);
            foreach (var day in request.Days)
            {
                var shares = Free(screen, day, hours);
                for (var i = 0; i < shares.Length; i++)
                {
                    if (shares[i] < request.Share) return new Conflict(screen, day * 24 + hours.From + i);
                }
            }
        }
        return null;
    }

    private void Change(Request request, int difference)
    {
        foreach (var screen in request.Screens.Span)
        {
            var hours = inventory.OpenHours(screen, request.Daypart);
            foreach (var day in request.Days)
            {
                foreach (ref var share in Free(screen, day, hours)) share = (byte)(share + difference);
            }
        }
    }
}

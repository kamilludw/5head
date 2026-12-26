using FiveHead;

/// <summary>Days are counted from 1970-01-01, minutes from its start.</summary>
internal static class Calendar
{
    public const int MinutesPerDay = 1440;
    public const int March = 3;
    public const int October = 10;

    /// <summary>The day number of a date. Years start in March here, which puts the leap day last.</summary>
    private static int DayNumber(int year, int month, int day)
    {
        if (month <= 2) year--;
        var monthsSinceMarch = (month + 9) % 12;
        var leapDays = year / 4 - year / 100 + year / 400;
        return 365 * year + leapDays + (153 * monthsSinceMarch + 2) / 5 + day - 1 - 719_468;
    }

    /// <summary>The last Sunday of a month with 31 days.</summary>
    public static int LastSunday(int year, int month)
    {
        var last = DayNumber(year, month, 31);
        // 1970-01-01 was a Thursday.
        return last - (last + 4) % 7;
    }

    /// <summary>When summer time is in force in a year, in UTC.</summary>
    public static Interval SummerTime(int year) =>
        new(LastSunday(year, March) * MinutesPerDay + 60, LastSunday(year, October) * MinutesPerDay + 60);
}

/// <summary>The three weeks around a change of the clocks.</summary>
/// <param name="Start">The first day, a Monday.</param>
/// <param name="Summer">When summer time is in force that year, in UTC.</param>
internal sealed record Window(int Start, Interval Summer)
{
    public const int Days = 21;
    private const int DaysBeforeChange = 13;

    public static Window Draw(Rng rng)
    {
        var year = 2026 + rng.Below(20);
        var change = Calendar.LastSunday(year, rng.Below(2) == 0 ? Calendar.March : Calendar.October);
        return new Window(change - DaysBeforeChange, Calendar.SummerTime(year));
    }

    /// <summary>Local times at which a screen is closed although its opening hours say otherwise.</summary>
    public List<Interval> DrawExceptions(Rng rng)
    {
        List<Interval> exceptions = [];
        for (var left = rng.Below(4); left > 0; left--)
        {
            var day = Start + rng.Below(Days);
            if (rng.Below(3) == 0)
            {
                exceptions.Add(new Interval(0, Calendar.MinutesPerDay * (1 + rng.Below(3))).OnDay(day));
                continue;
            }
            var from = 15 * rng.Below(96);
            exceptions.Add(new Interval(from, from + 15 * (1 + rng.Below(32))).OnDay(day));
        }
        return exceptions;
    }
}

/// <param name="Offset">Minutes ahead of UTC, without summer time.</param>
internal sealed record Zone(int Offset, bool HasSummerTime)
{
    public static readonly Zone[] All = [new(-60, true), new(0, true), new(60, true), new(120, true), new(0, false), new(180, false)];

    private int ToUtc(int local, Interval summer)
    {
        var standard = local - Offset;
        if (!HasSummerTime) return standard;
        var ahead = standard - 60;
        if (summer.Contains(ahead)) return ahead;
        // Neither reading is right for a minute that the clocks skip.
        return summer.Contains(standard) ? summer.From : standard;
    }

    public List<Interval> ToUtc(List<Interval> locals, Interval summer)
    {
        List<Interval> intervals = [];
        foreach (var (from, to) in locals)
        {
            var interval = new Interval(ToUtc(from, summer), ToUtc(to, summer));
            if (interval.From < interval.To) intervals.Add(interval);
        }
        return Intervals.Normalise(intervals);
    }
}

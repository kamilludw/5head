using FiveHead;

/// <param name="ZoneIndex">In <see cref="Zone.All"/>.</param>
/// <param name="Hours">Opening hours per weekday, Monday first, in local minutes of the day; they may end after midnight.</param>
internal sealed record Screen(int ZoneIndex, Interval[][] Hours)
{
    public static Screen Draw(Rng rng)
    {
        var zone = rng.Below(Zone.All.Length);
        var style = rng.Below(5);
        var hours = new Interval[7][];
        for (var weekday = 0; weekday < hours.Length; weekday++) hours[weekday] = DrawDay(rng, style);
        return new Screen(zone, hours);
    }

    private static Interval[] DrawDay(Rng rng, int style)
    {
        if (style == 0) return [new Interval(0, Calendar.MinutesPerDay)];
        if (rng.Below(8) == 0) return [];
        var from = 15 * (20 + rng.Below(24));
        var to = 15 * (72 + rng.Below(36));
        if (style != 4) return [new Interval(from, to)];
        var lunch = 15 * (48 + rng.Below(8));
        var back = lunch + 15 * (1 + rng.Below(6));
        return [new Interval(from, lunch), new Interval(back, to)];
    }

    /// <summary>When it is open, in UTC.</summary>
    /// <param name="exceptions">When it is closed all the same, in local time.</param>
    public List<Interval> Availability(List<Interval> exceptions, Window window)
    {
        var zone = Zone.All[ZoneIndex];
        List<Interval> locals = [];
        for (var d = 0; d < Window.Days; d++)
        {
            foreach (var period in Hours[d % 7]) locals.Add(period.OnDay(window.Start + d));
        }
        return Intervals.Subtract(zone.ToUtc(locals, window.Summer), zone.ToUtc(exceptions, window.Summer));
    }
}

/// <param name="EndDay">Exclusive.</param>
/// <param name="Weekdays">Bit 0 is Monday.</param>
/// <param name="Step">It runs on every <paramref name="Step"/>th screen, from <paramref name="Offset"/> on.</param>
internal sealed record Campaign(int FirstDay, int EndDay, int Weekdays, Interval[] Dayparts, int Step, int Offset)
{
    public static Campaign Draw(Rng rng, Window window)
    {
        var first = rng.Below(14);
        var firstDay = window.Start + first;
        var endDay = firstDay + 1 + rng.Below(Window.Days - first);
        var weekdays = 1 + rng.Below(127);
        var dayparts = new Interval[1 + rng.Below(2)];
        for (var n = 0; n < dayparts.Length; n++)
        {
            var from = 15 * rng.Below(96);
            dayparts[n] = new Interval(from, from + 15 * (4 + rng.Below(48)));
        }
        var step = 3 + rng.Below(8);
        return new Campaign(firstDay, endDay, weekdays, dayparts, step, rng.Below(step));
    }

    public bool RunsOn(int screen) => screen % Step == Offset;

    /// <summary>When the campaign may run, in UTC, for each zone.</summary>
    public List<Interval>[] PlanDayparts(Window window)
    {
        List<Interval> locals = [];
        for (var day = FirstDay; day < EndDay; day++)
        {
            if ((Weekdays >> (day - window.Start) % 7 & 1) == 0) continue;
            foreach (var daypart in Dayparts) locals.Add(daypart.OnDay(day));
        }
        return Array.ConvertAll(Zone.All, zone => zone.ToUtc(locals, window.Summer));
    }
}

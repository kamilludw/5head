/// <summary>Minutes. Whether they are local or UTC depends on where it is used.</summary>
/// <param name="To">Exclusive.</param>
internal readonly record struct Interval(int From, int To) : IComparable<Interval>
{
    public int CompareTo(Interval other) => From != other.From ? From.CompareTo(other.From) : To.CompareTo(other.To);

    public bool Contains(int minute) => minute >= From && minute < To;

    /// <summary>Moves minutes of the day to a day.</summary>
    public Interval OnDay(int day) => new(day * Calendar.MinutesPerDay + From, day * Calendar.MinutesPerDay + To);
}

/// <summary>Lists that are sorted by start, where no two overlap or touch.</summary>
internal static class Intervals
{
    /// <summary>Sorts the intervals in place and joins those that overlap or touch.</summary>
    public static List<Interval> Normalise(List<Interval> intervals)
    {
        intervals.Sort();
        List<Interval> joined = [];
        foreach (var interval in intervals)
        {
            if (joined.Count > 0 && interval.From <= joined[^1].To) joined[^1] = joined[^1] with { To = Math.Max(joined[^1].To, interval.To) };
            else joined.Add(interval);
        }
        return joined;
    }

    public static List<Interval> Subtract(List<Interval> intervals, List<Interval> holes)
    {
        List<Interval> rest = [];
        var first = 0;
        foreach (var (from, to) in intervals)
        {
            var start = from;
            while (first < holes.Count && holes[first].To <= start) first++;
            for (var h = first; h < holes.Count && holes[h].From < to; h++)
            {
                if (start < holes[h].From) rest.Add(new Interval(start, holes[h].From));
                start = holes[h].To;
            }
            if (start < to) rest.Add(new Interval(start, to));
        }
        return rest;
    }

    public static List<Interval> Intersect(List<Interval> xs, List<Interval> ys)
    {
        List<Interval> common = [];
        var (x, y) = (0, 0);
        while (x < xs.Count && y < ys.Count)
        {
            var from = Math.Max(xs[x].From, ys[y].From);
            var to = Math.Min(xs[x].To, ys[y].To);
            if (from < to) common.Add(new Interval(from, to));
            if (xs[x].To < ys[y].To) x++;
            else y++;
        }
        return common;
    }
}

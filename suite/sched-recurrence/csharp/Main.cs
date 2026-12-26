using System.Diagnostics;
using FiveHead;

const int WheelDays = 370;

Bench.Run(args, i =>
{
    var hash = new Hash();
    var rng = new Rng((uint)i);
    var year = 2026 + rng.Below(4);
    var plays = Playout.Plan(rng, year);
    var playout = new Playout(plays);
    for (var minute = 0; minute < WheelDays * Calendar.MinutesPerDay; minute++)
    {
        foreach (var id in playout.Wheel.Tick())
        {
            if (!playout.Wheel.Take(id)) continue;
            var started = playout.Fire(id);
            hash.AddInt(playout.Wheel.Now);
            hash.AddInt(id);
            hash.AddInt(playout.LivePlaysOf(plays[id].Rule));
            if (!started) continue;
            switch (rng.Below(16))
            {
                case 0:
                    playout.Cancel(rng.Below(plays.Length));
                    break;
                case 1:
                    playout.Postpone(rng.Below(plays.Length), 1 + rng.Below(4320));
                    break;
            }
        }
    }
    hash.AddInt(plays.Length);
    hash.AddInt(playout.Cancelled);
    hash.AddInt(playout.Postponed);
    return hash.Value;
});

/// <summary>A day is counted from 1970-01-01, a month from January of year 0, so that intervals can be added to them.</summary>
internal static class Calendar
{
    public const int MinutesPerDay = 1440;
    public const int Sunday = 6;
    public const int March = 3;
    public const int October = 10;

    public static int MonthIndex(int year, int month) => year * 12 + month - 1;

    /// <summary>Years start in March here, which puts the leap day last.</summary>
    public static int FirstOfMonth(int index)
    {
        var (year, monthsSinceMarch) = Math.DivRem(index - 2, 12);
        var daysBeforeMonth = (153 * monthsSinceMarch + 2) / 5;
        return 365 * year + year / 4 - year / 100 + year / 400 + daysBeforeMonth - 719_468;
    }

    /// <summary>The month that a day is in; the inverse of <see cref="FirstOfMonth"/>.</summary>
    public static int MonthOf(int day)
    {
        var (era, dayOfEra) = Math.DivRem(day + 719_468, 146_097);
        var yearOfEra = (dayOfEra - dayOfEra / 1460 + dayOfEra / 36_524 - dayOfEra / 146_096) / 365;
        var dayOfYear = dayOfEra - (365 * yearOfEra + yearOfEra / 4 - yearOfEra / 100);
        var monthsSinceMarch = (5 * dayOfYear + 2) / 153;
        return (era * 400 + yearOfEra) * 12 + monthsSinceMarch + 2;
    }

    /// <summary>0 is Monday.</summary>
    public static int WeekdayOf(int day) => (day + 3) % 7;

    public static int LastWeekdayOfMonth(int month, int weekday)
    {
        var last = FirstOfMonth(month + 1) - 1;
        return last - (WeekdayOf(last) - weekday + 7) % 7;
    }
}

/// <param name="Offset">Minutes ahead of UTC.</param>
internal sealed record Zone(int Offset, bool HasSummerTime)
{
    public static Zone Draw(Rng rng) => new(30 * (rng.Below(49) - 22), rng.Below(3) != 0);

    public int ToUtc(int localMinute)
    {
        var standard = localMinute - Offset;
        return HasSummerTime && IsSummerTime(standard - 60) ? standard - 60 : standard;
    }

    private static bool IsSummerTime(int minute)
    {
        var year = Calendar.MonthOf(minute / Calendar.MinutesPerDay) / 12;
        return minute >= ChangeIn(year, Calendar.March) && minute < ChangeIn(year, Calendar.October);
    }

    /// <summary>01:00 UTC on the last Sunday of the month.</summary>
    private static int ChangeIn(int year, int month) =>
        Calendar.LastWeekdayOfMonth(Calendar.MonthIndex(year, month), Calendar.Sunday) * Calendar.MinutesPerDay + 60;
}

/// <summary>Which day of a month a monthly pattern means.</summary>
internal abstract record MonthDay
{
    /// <summary>Null if the month has no such day.</summary>
    public abstract int? In(int month);
}

internal sealed record DayOfMonth(int Day) : MonthDay
{
    public override int? In(int month)
    {
        var day = Calendar.FirstOfMonth(month) + Day - 1;
        return day < Calendar.FirstOfMonth(month + 1) ? day : null;
    }
}

internal sealed record NthWeekday(int Weekday, int Nth) : MonthDay
{
    public override int? In(int month)
    {
        var first = Calendar.FirstOfMonth(month);
        return first + (Weekday - Calendar.WeekdayOf(first) + 7) % 7 + 7 * (Nth - 1);
    }
}

internal sealed record LastWeekday(int Weekday) : MonthDay
{
    public override int? In(int month) => Calendar.LastWeekdayOfMonth(month, Weekday);
}

internal abstract record Pattern
{
    /// <summary>The days from <paramref name="first"/> to <paramref name="last"/> on which the pattern falls, in order.</summary>
    public abstract List<int> MatchingDays(int first, int last);

    public static Pattern Draw(Rng rng) => rng.Below(4) switch
    {
        0 => new Daily(1 + rng.Below(3)),
        1 => new Weekly(1 + rng.Below(3), 1 + rng.Below(127)),
        2 => new Monthly(1 + rng.Below(2), new DayOfMonth(1 + rng.Below(31))),
        _ => new Monthly(1 + rng.Below(2), DrawWeekday(rng)),
    };

    private static MonthDay DrawWeekday(Rng rng)
    {
        var weekday = rng.Below(7);
        var nth = rng.Below(5);
        return nth == 0 ? new LastWeekday(weekday) : new NthWeekday(weekday, nth);
    }
}

internal sealed record Daily(int Interval) : Pattern
{
    public override List<int> MatchingDays(int first, int last)
    {
        var days = new List<int>();
        for (var day = first; day <= last; day += Interval) days.Add(day);
        return days;
    }
}

/// <param name="Weekdays">Bit 0 is Monday.</param>
internal sealed record Weekly(int Interval, int Weekdays) : Pattern
{
    public override List<int> MatchingDays(int first, int last)
    {
        var days = new List<int>();
        for (var monday = first - Calendar.WeekdayOf(first); monday <= last; monday += 7 * Interval)
        {
            for (var weekday = 0; weekday < 7; weekday++)
            {
                var day = monday + weekday;
                if ((Weekdays >> weekday & 1) == 1 && day >= first && day <= last) days.Add(day);
            }
        }
        return days;
    }
}

internal sealed record Monthly(int Interval, MonthDay MonthDay) : Pattern
{
    public override List<int> MatchingDays(int first, int last)
    {
        var days = new List<int>();
        for (var month = Calendar.MonthOf(first); Calendar.FirstOfMonth(month) <= last; month += Interval)
        {
            if (MonthDay.In(month) is { } day && day >= first && day <= last) days.Add(day);
        }
        return days;
    }
}

internal abstract record End;

internal sealed record Until(int Day) : End;

internal sealed record AfterCount(int Count) : End;

/// <param name="From">Local minutes from midnight.</param>
/// <param name="To">Above 1440 if the daypart ends the next day.</param>
internal sealed record Rule(Pattern Pattern, int FirstDay, End End, HashSet<int> Excluded, int From, int To)
{
    public static Rule Draw(Rng rng, int newYear)
    {
        var pattern = Pattern.Draw(rng);
        var firstDay = newYear + rng.Below(120);
        End end = rng.Below(2) == 0 ? new Until(firstDay + rng.Below(365)) : new AfterCount(1 + rng.Below(200));
        var excluded = Enumerable.Range(0, rng.Below(12)).Select(_ => firstDay + rng.Below(200)).ToHashSet();
        var from = 15 * rng.Below(96);
        return new Rule(pattern, firstDay, end, excluded, from, from + 15 * (1 + rng.Below(40)));
    }

    public int[] Occurrences(int lastDay)
    {
        IEnumerable<int> days = End switch
        {
            Until(var day) => Pattern.MatchingDays(FirstDay, Math.Min(day, lastDay)),
            AfterCount(var count) => Pattern.MatchingDays(FirstDay, lastDay).Take(count),
            _ => throw new UnreachableException(),
        };
        return [.. days.Where(day => !Excluded.Contains(day))];
    }
}

/// <summary>Holds timers by id, from 0. Minutes are counted from the wheel's start.</summary>
internal sealed class TimerWheel(int count)
{
    private const int LevelBits = 6;
    private const int LevelSize = 1 << LevelBits;
    private const int Levels = 4;
    private const int Unscheduled = -1;

    private sealed class Timer(int id)
    {
        public int Id => id;
        public int Due { get; set; }
        public int Bucket { get; set; } = Unscheduled;
        public Timer? Previous { get; set; }
        public Timer? Next { get; set; }
    }

    private readonly Timer[] timers = [.. Enumerable.Range(0, count).Select(id => new Timer(id))];
    /// <summary>First timer of each bucket, level by level.</summary>
    private readonly Timer?[] heads = new Timer?[Levels * LevelSize];

    public int Now { get; private set; }

    /// <summary>The timer must not be scheduled yet. One that is overdue fires in the next minute.</summary>
    public void Schedule(int id, int due)
    {
        timers[id].Due = Math.Max(due, Now + 1);
        Link(timers[id]);
    }

    /// <summary>The timer must be scheduled.</summary>
    public void Unschedule(int id)
    {
        var timer = timers[id];
        if (timer.Previous is null) heads[timer.Bucket] = timer.Next;
        else timer.Previous.Next = timer.Next;
        if (timer.Next is not null) timer.Next.Previous = timer.Previous;
        timer.Bucket = Unscheduled;
    }

    /// <summary>Moves on by a minute and returns the timers that are due, in order. Call <see cref="Take"/> before firing each.</summary>
    public List<int> Tick()
    {
        Now++;
        for (var level = 1; level < Levels && Now % (1 << (level * LevelBits)) == 0; level++) Cascade(level);
        var due = IdsIn(Now % LevelSize);
        due.Sort();
        return due;
    }

    /// <summary>Unschedules a due timer; false if firing an earlier one has already cancelled or postponed it.</summary>
    public bool Take(int id)
    {
        if (timers[id].Bucket != Now % LevelSize) return false;
        Unschedule(id);
        return true;
    }

    /// <summary>Spreads the current bucket of a level over the levels below.</summary>
    private void Cascade(int level)
    {
        var bucket = BucketOf(level, Now);
        var ids = IdsIn(bucket);
        heads[bucket] = null;
        foreach (var id in ids) Link(timers[id]);
    }

    private List<int> IdsIn(int bucket)
    {
        var ids = new List<int>();
        for (var timer = heads[bucket]; timer is not null; timer = timer.Next) ids.Add(timer.Id);
        return ids;
    }

    private void Link(Timer timer)
    {
        var wait = timer.Due - Now;
        var level = 0;
        while (wait >= 1 << ((level + 1) * LevelBits)) level++;
        timer.Bucket = BucketOf(level, timer.Due);
        timer.Previous = null;
        timer.Next = heads[timer.Bucket];
        if (timer.Next is not null) timer.Next.Previous = timer;
        heads[timer.Bucket] = timer;
    }

    private static int BucketOf(int level, int minute) => level * LevelSize + (minute >> (level * LevelBits)) % LevelSize;
}

internal enum State
{
    Waiting,
    Live,
    Ended,
    Cancelled,
}

internal sealed class Play(int rule, int start, int end)
{
    public int Rule => rule;
    public State State { get; set; }
    public int Start { get; set; } = start;
    public int End { get; set; } = end;
}

/// <summary>Starts and ends plays as the wheel's timers fire; a play's timer has the play's index as id.</summary>
internal sealed class Playout
{
    private const int Rules = 300;
    private const int ZonesPerRule = 8;
    private const int DaysBefore = 2;

    private readonly Play[] plays;
    private readonly int[] live = new int[Rules];

    public Playout(Play[] plays)
    {
        this.plays = plays;
        Wheel = new TimerWheel(plays.Length);
        for (var id = 0; id < plays.Length; id++) Wheel.Schedule(id, plays[id].Start);
    }

    public TimerWheel Wheel { get; }
    public int Cancelled { get; private set; }
    public int Postponed { get; private set; }

    /// <summary>Every occurrence of random rules, in minutes from <see cref="DaysBefore"/> days before the year.</summary>
    public static Play[] Plan(Rng rng, int year)
    {
        var newYear = Calendar.FirstOfMonth(Calendar.MonthIndex(year, 1));
        var lastDay = Calendar.FirstOfMonth(Calendar.MonthIndex(year + 1, 1)) - 1;
        var epoch = (newYear - DaysBefore) * Calendar.MinutesPerDay;
        var plays = new List<Play>();
        for (var id = 0; id < Rules; id++)
        {
            var rule = Rule.Draw(rng, newYear);
            var days = rule.Occurrences(lastDay);
            for (var n = 0; n < ZonesPerRule; n++)
            {
                var zone = Zone.Draw(rng);
                foreach (var day in days)
                {
                    var midnight = day * Calendar.MinutesPerDay;
                    plays.Add(new Play(id, zone.ToUtc(midnight + rule.From) - epoch, zone.ToUtc(midnight + rule.To) - epoch));
                }
            }
        }
        return [.. plays];
    }

    public int LivePlaysOf(int rule) => live[rule];

    /// <summary>Starts or ends the play; true if it started.</summary>
    public bool Fire(int id)
    {
        var play = plays[id];
        if (play.State == State.Live)
        {
            play.State = State.Ended;
            live[play.Rule]--;
            return false;
        }
        play.State = State.Live;
        live[play.Rule]++;
        Wheel.Schedule(id, play.End);
        return true;
    }

    public void Cancel(int id)
    {
        var play = plays[id];
        if (play.State is State.Ended or State.Cancelled) return;
        if (play.State == State.Live) live[play.Rule]--;
        play.State = State.Cancelled;
        Wheel.Unschedule(id);
        Cancelled++;
    }

    public void Postpone(int id, int minutes)
    {
        var play = plays[id];
        if (play.State != State.Waiting) return;
        play.Start += minutes;
        play.End += minutes;
        Wheel.Unschedule(id);
        Wheel.Schedule(id, play.Start);
        Postponed++;
    }
}

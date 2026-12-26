using System.Globalization;

internal sealed record Field(int Min, int Max, params string[] Names)
{
    public static readonly Field[] All =
    [
        new(0, 59),
        new(0, 23),
        new(1, 31),
        new(1, 12, "JAN", "FEB", "MAR", "APR", "MAY", "JUN", "JUL", "AUG", "SEP", "OCT", "NOV", "DEC"),
        new(0, 7, "SUN", "MON", "TUE", "WED", "THU", "FRI", "SAT"),
    ];
}

internal enum CronError
{
    FieldCount,
    BadValue,
    OutOfRange,
    ReversedRange,
    BadStep,
}

internal sealed class CronException(CronError error, int field) : Exception($"{error} in field {field}")
{
    public CronError Error { get; } = error;
    public int Field { get; } = field;
}

/// <summary>The values of each field, ascending.</summary>
/// <param name="Weekdays">0 is Sunday.</param>
/// <param name="EitherDay">Whether a matching day of the month or a matching weekday is enough.</param>
internal sealed record Schedule(int[] Minutes, int[] Hours, int[] Days, int[] Months, int[] Weekdays, bool EitherDay)
{
    private const int SearchYears = 10;
    private const int MinutesPerDay = 1440;

    /// <exception cref="CronException">The expression is not valid.</exception>
    public static Schedule Parse(string expression)
    {
        if (expression.Split(' ') is not [var minutes, var hours, var days, var months, var weekdays]) throw new CronException(CronError.FieldCount, 0);
        return new Schedule(
            ParseField(minutes, 0), ParseField(hours, 1), ParseField(days, 2), ParseField(months, 3), FoldSunday(ParseField(weekdays, 4)),
            !days.StartsWith('*') && !weekdays.StartsWith('*'));
    }

    private static int[] ParseField(ReadOnlySpan<char> text, int index)
    {
        var allowed = new bool[Field.All[index].Max + 1];
        foreach (var item in text.Split(','))
        {
            var (from, to, step) = ParseItem(text[item], index);
            for (long value = from; value <= to; value += step) allowed[value] = true;
        }
        return Enumerable.Range(0, allowed.Length).Where(value => allowed[value]).ToArray();
    }

    private static (int From, int To, int Step) ParseItem(ReadOnlySpan<char> text, int index)
    {
        var slash = text.IndexOf('/');
        var range = slash < 0 ? text : text[..slash];
        var (from, to) = (Field.All[index].Min, Field.All[index].Max);
        if (range is not "*")
        {
            var dash = range.IndexOf('-');
            from = ParseValue(dash < 0 ? range : range[..dash], index);
            if (dash >= 0) to = ParseValue(range[(dash + 1)..], index);
            else if (slash < 0) to = from;
            if (from > to) throw new CronException(CronError.ReversedRange, index);
        }
        if (slash < 0) return (from, to, 1);
        return TryParseNumber(text[(slash + 1)..], out var step) && step > 0 ? (from, to, step) : throw new CronException(CronError.BadStep, index);
    }

    private static int ParseValue(ReadOnlySpan<char> text, int index)
    {
        var (min, max, names) = Field.All[index];
        if (!TryParseNumber(text, out var value))
        {
            var name = IndexOfName(names, text);
            if (name < 0) throw new CronException(CronError.BadValue, index);
            value = min + name;
        }
        return value >= min && value <= max ? value : throw new CronException(CronError.OutOfRange, index);
    }

    private static bool TryParseNumber(ReadOnlySpan<char> text, out int number) =>
        int.TryParse(text, NumberStyles.None, CultureInfo.InvariantCulture, out number);

    private static int IndexOfName(string[] names, ReadOnlySpan<char> text)
    {
        for (var n = 0; n < names.Length; n++)
        {
            if (text.Equals(names[n], StringComparison.OrdinalIgnoreCase)) return n;
        }
        return -1;
    }

    /// <summary>Sunday is both 0 and 7 in an expression, and 0 from here on.</summary>
    private static int[] FoldSunday(int[] weekdays) => weekdays switch
    {
        [0, .. var rest, 7] => [0, .. rest],
        [.. var rest, 7] => [0, .. rest],
        _ => weekdays,
    };

    public int? NextFire(int after)
    {
        var start = after + 1;
        var today = start / MinutesPerDay;
        var time = NextTime(start % MinutesPerDay);
        if (NextDay(time is null ? today + 1 : today) is not { } day) return null;
        return day * MinutesPerDay + (day == today && time is { } later ? later : Hours[0] * 60 + Minutes[0]);
    }

    /// <summary>The first matching minute of the day that is not before <paramref name="from"/>.</summary>
    private int? NextTime(int from)
    {
        var hour = from / 60;
        if (Hours.Contains(hour))
        {
            var m = Array.FindIndex(Minutes, minute => minute >= from % 60);
            if (m >= 0) return hour * 60 + Minutes[m];
        }
        var h = Array.FindIndex(Hours, later => later > hour);
        return h >= 0 ? Hours[h] * 60 + Minutes[0] : null;
    }

    /// <summary>The first matching day that is not before <paramref name="from"/>.</summary>
    private int? NextDay(int from)
    {
        var (year, month, day) = Calendar.DateOf(from);
        var lastYear = year + SearchYears;
        while (year <= lastYear)
        {
            if (Months.Contains(month))
            {
                var beforeMonth = Calendar.DayNumber(year, month, 1) - 1;
                var length = Calendar.DaysInMonth(year, month);
                for (; day <= length; day++)
                {
                    var inDays = Days.Contains(day);
                    // 1970-01-01 was a Thursday.
                    var inWeekdays = Weekdays.Contains((beforeMonth + day + 4) % 7);
                    if (inDays && inWeekdays || EitherDay && (inDays || inWeekdays)) return beforeMonth + day;
                }
            }
            day = 1;
            month++;
            if (month > 12)
            {
                month = 1;
                year++;
            }
        }
        return null;
    }
}

/// <summary>Days are counted from 1970-01-01.</summary>
internal static class Calendar
{
    /// <summary>Years start in March here, which puts the leap day last.</summary>
    public static int DayNumber(int year, int month, int day)
    {
        if (month <= 2) year--;
        var monthsSinceMarch = (month + 9) % 12;
        var leapDays = year / 4 - year / 100 + year / 400;
        return 365 * year + leapDays + (153 * monthsSinceMarch + 2) / 5 + day - 1 - 719_468;
    }

    /// <summary>The inverse of <see cref="DayNumber"/>, for days from 1970 on.</summary>
    public static (int Year, int Month, int Day) DateOf(int dayNumber)
    {
        var (era, dayOfEra) = Math.DivRem(dayNumber + 719_468, 146_097);
        var yearOfEra = (dayOfEra - dayOfEra / 1460 + dayOfEra / 36_524 - dayOfEra / 146_096) / 365;
        var dayOfYear = dayOfEra - (365 * yearOfEra + yearOfEra / 4 - yearOfEra / 100);
        var monthsSinceMarch = (5 * dayOfYear + 2) / 153;
        var month = monthsSinceMarch < 10 ? monthsSinceMarch + 3 : monthsSinceMarch - 9;
        return (era * 400 + yearOfEra + (month <= 2 ? 1 : 0), month, dayOfYear - (153 * monthsSinceMarch + 2) / 5 + 1);
    }

    public static int DaysInMonth(int year, int month) => month switch
    {
        2 => year % 4 == 0 && (year % 100 != 0 || year % 400 == 0) ? 29 : 28,
        4 or 6 or 9 or 11 => 30,
        _ => 31,
    };
}

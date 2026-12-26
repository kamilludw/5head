using FiveHead;

const int LineCount = 100_000;

var setup = new Rng(10);
var lines = Pool.Make(LineCount, 9).Select(screen => LineWriter.Write(screen, setup)).ToArray();

Bench.Run(args, i =>
{
    var start = new Rng((uint)i).Below(LineCount);
    var hash = new Hash();
    var counts = new int[4, 6];
    var logged = 0;
    for (var n = 0; n < 80_000; n++)
    {
        try
        {
            HashRecord(hash, RecordParser.ParseRecord(lines[(start + n) % LineCount]));
        }
        catch (FieldException error)
        {
            var kind = HashCause(hash, error.Cause);
            hash.AddInt((int)error.Field);
            counts[kind, (int)error.Field]++;
            if (logged++ < 20) hash.AddString($"line {n}: {error.Message}");
        }
    }
    foreach (var count in counts) hash.AddInt(count);
    return hash.Value;
});

static void HashRecord(Hash hash, ScreenRecord record)
{
    hash.AddInt(record.Id);
    hash.AddInt(record.Size.Width);
    hash.AddInt(record.Size.Height);
    hash.AddInt(record.Hours.Opens);
    hash.AddInt(record.Hours.Closes);
    hash.AddInt(record.FloorCents);
    hash.AddInt(record.Position.Latitude);
    hash.AddInt(record.Position.Longitude);
    hash.AddInt(record.Venue);
}

// Hashes what the error carries and returns the number of its kind.
static int HashCause(Hash hash, ValueException cause)
{
    switch (cause)
    {
        case MissingException:
            hash.AddInt(0);
            return 0;
        case MalformedException malformed:
            hash.AddInt(1);
            hash.AddString(malformed.Text);
            return 1;
        case OutOfRangeException outOfRange:
            hash.AddInt(2);
            hash.AddInt(outOfRange.Value);
            return 2;
        case UnknownException unknown:
            hash.AddInt(3);
            hash.AddString(unknown.Text);
            return 3;
        default:
            throw cause;
    }
}

internal enum Field { Code, Size, Hours, Floor, Position, Venue }

internal readonly record struct Size(long Width, long Height);

/// <summary>Minutes after midnight.</summary>
internal readonly record struct Hours(long Opens, long Closes);

/// <summary>In 1/10,000 degree.</summary>
internal readonly record struct Position(long Latitude, long Longitude);

internal sealed record ScreenRecord(long Id, Size Size, Hours Hours, long FloorCents, Position Position, int Venue);

/// <summary>What is wrong with a value; which field it belongs to is known one level up.</summary>
internal abstract class ValueException : Exception;

internal sealed class MissingException : ValueException
{
    public override string Message => "missing";
}

internal sealed class MalformedException(ReadOnlySpan<char> text) : ValueException
{
    public string Text { get; } = text.ToString();
    public override string Message => $"cannot read \"{Text}\"";
}

internal sealed class OutOfRangeException(long value, long min, long max) : ValueException
{
    public long Value => value;
    public override string Message => $"{value} is not between {min} and {max}";
}

internal sealed class UnknownException(ReadOnlySpan<char> text) : ValueException
{
    public string Text { get; } = text.ToString();
    public override string Message => $"unknown name \"{Text}\"";
}

internal sealed class FieldException(Field field, ValueException cause) : Exception(null, cause)
{
    public Field Field { get; } = field;
    public ValueException Cause => cause;
    public override string Message => $"{Field.ToString().ToLowerInvariant()}: {cause.Message}";
}

internal static class RecordParser
{
    public static ScreenRecord ParseRecord(string line)
    {
        var fields = line.Split(';');
        return new ScreenRecord(
            ParseField(Field.Code, fields, ParseCode),
            ParseField(Field.Size, fields, ParseSize),
            ParseField(Field.Hours, fields, ParseHours),
            ParseField(Field.Floor, fields, ParseMoney),
            ParseField(Field.Position, fields, ParsePosition),
            ParseField(Field.Venue, fields, ParseVenue));
    }

    private static T ParseField<T>(Field field, string[] fields, Func<ReadOnlySpan<char>, T> parse)
    {
        try
        {
            return parse(Required(fields, (int)field));
        }
        catch (ValueException cause)
        {
            throw new FieldException(field, cause);
        }
    }

    private static string Required(string[] fields, int index)
    {
        if (index >= fields.Length || fields[index] == "") throw new MissingException();
        return fields[index];
    }

    private static long Within(long value, long min, long max)
    {
        if (value < min || value > max) throw new OutOfRangeException(value, min, max);
        return value;
    }

    private static void Cut(ReadOnlySpan<char> text, char separator, out ReadOnlySpan<char> before, out ReadOnlySpan<char> after)
    {
        var at = text.IndexOf(separator);
        if (at == -1) throw new MalformedException(text);
        before = text[..at];
        after = text[(at + 1)..];
    }

    private static long ParseDigits(ReadOnlySpan<char> text)
    {
        if (text.Length is 0 or > 9) throw new MalformedException(text);
        var value = 0L;
        foreach (var c in text)
        {
            if (!char.IsAsciiDigit(c)) throw new MalformedException(text);
            value = value * 10 + (c - '0');
        }
        return value;
    }

    /// <summary>The value in units of the last decimal: <paramref name="one"/> is 10 to the power of <paramref name="decimals"/>.</summary>
    private static long ParseDecimal(ReadOnlySpan<char> text, int decimals, int one)
    {
        var isNegative = text.StartsWith('-');
        Cut(isNegative ? text[1..] : text, '.', out var whole, out var fraction);
        if (fraction.Length != decimals) throw new MalformedException(text);
        var value = ParseDigits(whole) * one + ParseDigits(fraction);
        return isNegative ? -value : value;
    }

    private static long ParseCode(ReadOnlySpan<char> text)
    {
        if (!text.StartsWith("SCR-")) throw new MalformedException(text);
        return Within(ParseDigits(text[4..]), 1, 999_999);
    }

    private static long ParseDimension(ReadOnlySpan<char> text) => Within(ParseDigits(text), 1, 16_384);

    private static Size ParseSize(ReadOnlySpan<char> text)
    {
        Cut(text, 'x', out var width, out var height);
        return new Size(ParseDimension(width), ParseDimension(height));
    }

    private static long ParsePart(ReadOnlySpan<char> text, int max) => Within(ParseDigits(text), 0, max);

    private static long ParseTime(ReadOnlySpan<char> text)
    {
        Cut(text, ':', out var hour, out var minute);
        return ParsePart(hour, 24) * 60 + ParsePart(minute, 59);
    }

    private static Hours ParseHours(ReadOnlySpan<char> text)
    {
        Cut(text, '-', out var from, out var to);
        var opens = ParseTime(from);
        return new Hours(opens, Within(ParseTime(to), opens + 1, 1440));
    }

    private static long ParseMoney(ReadOnlySpan<char> text) => Within(ParseDecimal(text, 2, 100), 1, 100_000);

    private static long ParseDegrees(ReadOnlySpan<char> text, int max) =>
        Within(ParseDecimal(text, 4, 10_000), -max * 10_000, max * 10_000);

    private static Position ParsePosition(ReadOnlySpan<char> text)
    {
        Cut(text, ',', out var latitude, out var longitude);
        return new Position(ParseDegrees(latitude, 90), ParseDegrees(longitude, 180));
    }

    private static int ParseVenue(ReadOnlySpan<char> text)
    {
        for (var venue = 0; venue < Pool.Venues.Length; venue++)
        {
            if (text.SequenceEqual(Pool.Venues[venue])) return venue;
        }
        throw new UnknownException(text);
    }
}

/// <summary>Writes the lines, three in ten of them damaged.</summary>
internal static class LineWriter
{
    private static readonly string[] UnknownVenues = ["kiosk", "library", "museum", "harbour"];

    public static string Write(Screen s, Rng rng)
    {
        var opens = $"{s.OpenHour:D2}:{15 * rng.Below(4):D2}";
        var closes = $"{s.CloseHour:D2}:00";
        var longitude = FormatDegrees(s.Lon);
        string[] fields =
        [
            s.Code, $"{s.Width}x{s.Height}", $"{opens}-{closes}", $"{s.FloorCents / 100}.{s.FloorCents % 100:D2}",
            $"{FormatDegrees(s.Lat)},{longitude}", s.Venue,
        ];
        if (rng.Below(10) >= 3) return string.Join(';', fields);

        switch (rng.Below(11))
        {
            case 0:
                fields = fields[..(1 + rng.Below(5))];
                break;
            case 1:
                fields[rng.Below(6)] = "";
                break;
            case 2 or 3 or 4:
                var damaged = rng.Below(6);
                var text = fields[damaged];
                var at = rng.Below(text.Length);
                fields[damaged] = $"{text[..at]}#{text[(at + 1)..]}";
                break;
            case 5:
                fields[(int)Field.Size] = $"{20_000 + rng.Below(10_000)}x{s.Height}";
                break;
            case 6:
                fields[(int)Field.Hours] = $"{25 + rng.Below(75)}:00-{closes}";
                break;
            case 7:
                fields[(int)Field.Hours] = $"{opens}-00:00";
                break;
            case 8:
                fields[(int)Field.Position] = $"{90 + rng.Below(10)}.{1 + rng.Below(9999):D4},{longitude}";
                break;
            case 9:
                fields[(int)Field.Venue] = UnknownVenues[rng.Below(4)];
                break;
            default:
                fields[(int)Field.Floor] = "0.00";
                break;
        }
        return string.Join(';', fields);
    }

    private static string FormatDegrees(double degrees)
    {
        var scaled = (int)Math.Floor(degrees * 10_000 + 0.5);
        var sign = scaled < 0 ? "-" : "";
        return $"{sign}{Math.Abs(scaled) / 10_000}.{Math.Abs(scaled) % 10_000:D4}";
    }
}

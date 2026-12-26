using System.Globalization;
using System.Text;
using FiveHead;
using static System.FormattableString;

var feed = Feed.Make();

Bench.Run(args, i =>
{
    var skipped = new Rng((uint)i).Below(5000);
    var (frames, errors) = Ingest(feed.Text.AsMemory(feed.Starts[skipped]));
    var hash = new Hash();
    hash.AddInt(frames.Count);
    for (var n = 0; n < frames.Count; n++) HashFrame(hash, frames[n], withText: n % 8 == 0);
    hash.AddInt(errors.Count);
    foreach (var error in errors) HashError(hash, error);
    return hash.Value;
});

static (List<Frame> Frames, List<RowError> Errors) Ingest(ReadOnlyMemory<char> text)
{
    var frames = new List<Frame>();
    var errors = new List<RowError>();
    var lineOf = new Dictionary<string, int>();
    foreach (var row in new Reader(text).Rows())
    {
        if (Validation.Normalise(row, errors) is not { } frame) continue;
        if (lineOf.TryAdd(frame.Code, row.Line)) frames.Add(frame);
        else errors.Add(new Duplicate(row.Line, frame.Code, lineOf[frame.Code]));
    }
    return (frames, errors);
}

static void HashFrame(Hash hash, Frame f, bool withText)
{
    hash.AddFloat(f.Lat);
    hash.AddFloat(f.Lon);
    foreach (var n in (ReadOnlySpan<int>)[f.Width, f.Height, f.FloorCents, f.WeeklyImpressions, f.OpenHour, f.CloseHour, f.Tags.Count]) hash.AddInt(n);
    if (!withText) return;
    foreach (var text in (ReadOnlySpan<string>)[f.Code, f.Name, f.Country, f.City, f.Venue, .. f.Tags]) hash.AddString(text);
}

static void HashError(Hash hash, RowError error)
{
    switch (error)
    {
        case WrongCellCount(var line, var found):
            hash.AddInt(0);
            hash.AddInt(line);
            hash.AddInt(found);
            break;
        case Malformed(var line):
            hash.AddInt(1);
            hash.AddInt(line);
            break;
        case Missing(var line, var column):
            hash.AddInt(2);
            hash.AddInt(line);
            hash.AddInt((int)column);
            break;
        case Invalid(var line, var column, var text):
            hash.AddInt(3);
            hash.AddInt(line);
            hash.AddInt((int)column);
            hash.AddString(text);
            break;
        case Duplicate(var line, var code, var firstLine):
            hash.AddInt(4);
            hash.AddInt(line);
            hash.AddString(code);
            hash.AddInt(firstLine);
            break;
    }
}

internal enum Column { Code, Name, Country, City, Lat, Lon, Venue, Size, Floor, Impressions, Hours, Tags }

internal sealed record Frame(
    string Code, string Name, string Country, string City, double Lat, double Lon, string Venue, int Width, int Height,
    int FloorCents, int WeeklyImpressions, int OpenHour, int CloseHour, List<string> Tags);

internal abstract record RowError(int Line);
internal sealed record WrongCellCount(int Line, int Found) : RowError(Line);
internal sealed record Malformed(int Line) : RowError(Line);
internal sealed record Missing(int Line, Column Column) : RowError(Line);
internal sealed record Invalid(int Line, Column Column, string Text) : RowError(Line);
internal sealed record Duplicate(int Line, string Code, int FirstLine) : RowError(Line);

internal sealed record Row(int Line, List<ReadOnlyMemory<char>> Cells, bool IsMalformed);

internal sealed class Reader(ReadOnlyMemory<char> text)
{
    public const int ColumnCount = 12;

    private enum State { Start, Bare, Quoted, Closed }

    private int position;
    private int line = 1;

    /// <summary>All but the blank ones.</summary>
    public IEnumerable<Row> Rows()
    {
        while (position < text.Length)
        {
            var row = ReadRow();
            if (row.Cells.Count > 1 || !row.Cells[0].Span.IsWhiteSpace()) yield return row;
        }
    }

    private Row ReadRow()
    {
        var chars = text.Span;
        var firstLine = line;
        var cells = new List<ReadOnlyMemory<char>>(ColumnCount);
        var isMalformed = false;
        var state = State.Start;
        var unescaped = "";
        var from = position;
        var closedAt = 0;
        for (var pos = position; pos < chars.Length; pos++)
        {
            var c = chars[pos];
            if (c == '\n') line++;

            switch (state, c)
            {
                case (State.Quoted, '"'):
                    state = State.Closed;
                    closedAt = pos;
                    break;
                case (State.Quoted, _):
                    break;
                case (_, ',' or '\n'):
                    cells.Add(EndCell(unescaped, from, state == State.Closed ? closedAt : pos));
                    if (c == '\n')
                    {
                        position = pos + 1;
                        return new Row(firstLine, cells, isMalformed);
                    }
                    state = State.Start;
                    unescaped = "";
                    from = pos + 1;
                    break;
                case (State.Start, '"'):
                    state = State.Quoted;
                    from = pos + 1;
                    break;
                case (State.Start, _) when !IsSpace(c):
                    state = State.Bare;
                    break;
                case (State.Closed, '"') when closedAt == pos - 1:
                    unescaped = string.Concat(unescaped, chars[from..pos]);
                    state = State.Quoted;
                    from = pos + 1;
                    break;
                case (State.Closed, _) when !IsSpace(c):
                    isMalformed = true;
                    break;
            }
        }
        cells.Add(EndCell(unescaped, from, state == State.Closed ? closedAt : chars.Length));
        position = chars.Length;
        return new Row(firstLine, cells, isMalformed || state == State.Quoted);
    }

    private ReadOnlyMemory<char> EndCell(string unescaped, int from, int end)
    {
        var last = text[from..end];
        return unescaped.Length == 0 ? last : string.Concat(unescaped, last.Span).AsMemory();
    }

    private static bool IsSpace(char c) => c is ' ' or '\t' or '\r';
}

internal static class Validation
{
    private static readonly HashSet<string> Countries = [.. Pool.Countries];
    private static readonly HashSet<string> Venues = [.. Pool.Venues];
    private static readonly HashSet<string> Tags = [.. Pool.Tags];

    /// <summary>Gets a trimmed cell. False if it is invalid; an empty one always is, except for the tags.</summary>
    private delegate bool TryParse<T>(ReadOnlySpan<char> cell, out T value);

    /// <summary>Null if the row is faulty; then <paramref name="errors"/> has the reasons.</summary>
    public static Frame? Normalise(Row row, List<RowError> errors)
    {
        if (row.IsMalformed)
        {
            errors.Add(new Malformed(row.Line));
            return null;
        }
        if (row.Cells.Count != Reader.ColumnCount)
        {
            errors.Add(new WrongCellCount(row.Line, row.Cells.Count));
            return null;
        }
        // `&` goes on after a faulty cell, to report them all.
        var isValid = Read(Column.Code, TryParseCode, out string code)
            & Read(Column.Name, TryParseText, out string name)
            & Read(Column.Country, TryParseCountry, out string country)
            & Read(Column.City, TryParseText, out string city)
            & Read(Column.Lat, (cell, out degrees) => TryParseDegrees(cell, 90, out degrees), out double lat)
            & Read(Column.Lon, (cell, out degrees) => TryParseDegrees(cell, 180, out degrees), out double lon)
            & Read(Column.Venue, TryParseVenue, out string venue)
            & Read(Column.Size, TryParseSize, out (int Width, int Height) size)
            & Read(Column.Floor, TryParseCents, out int floorCents)
            & Read(Column.Impressions, TryParseCount, out int weeklyImpressions)
            & Read(Column.Hours, TryParseHours, out (int Open, int Close) hours)
            & Read(Column.Tags, TryParseTags, out List<string> tags);
        return isValid
            ? new Frame(code, name, country, city, lat, lon, venue, size.Width, size.Height, floorCents, weeklyImpressions, hours.Open, hours.Close, tags)
            : null;

        bool Read<T>(Column column, TryParse<T> tryParse, out T value)
        {
            var text = row.Cells[(int)column].Span.Trim();
            if (tryParse(text, out value)) return true;
            errors.Add(text.IsEmpty ? new Missing(row.Line, column) : new Invalid(row.Line, column, text.ToString()));
            return false;
        }
    }

    private static bool TryParseCode(ReadOnlySpan<char> cell, out string code)
    {
        code = cell.ToString().ToUpperInvariant();
        return code.Length == 10 && code.StartsWith("SCR-", StringComparison.Ordinal) && !code.AsSpan(4).ContainsAnyExceptInRange('0', '9');
    }

    private static bool TryParseText(ReadOnlySpan<char> cell, out string text)
    {
        text = string.Join(' ', cell.ToString().Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries));
        return text.Length > 0;
    }

    private static bool TryParseCountry(ReadOnlySpan<char> cell, out string country)
    {
        country = cell.ToString().ToUpperInvariant();
        if (country == "UK") country = "GB";
        return Countries.Contains(country);
    }

    private static bool TryParseVenue(ReadOnlySpan<char> cell, out string venue)
    {
        venue = cell.ToString().ToLowerInvariant().Replace(' ', '_').Replace('-', '_');
        return Venues.Contains(venue);
    }

    private static bool TryParseDecimal(ReadOnlySpan<char> cell, out double value)
    {
        value = 0;
        var text = cell.ToString().Replace(',', '.');
        var unsigned = text.StartsWith('-') ? text.AsSpan(1) : text;
        var points = unsigned.Count('.');
        return points <= 1 && unsigned.Length > points && !unsigned.ContainsAnyExcept(".0123456789")
            && double.TryParse(text, NumberStyles.Float, CultureInfo.InvariantCulture, out value);
    }

    private static bool TryParseDegrees(ReadOnlySpan<char> cell, double limit, out double degrees) =>
        TryParseDecimal(cell, out degrees) && Math.Abs(degrees) <= limit;

    private static bool TryParseCents(ReadOnlySpan<char> cell, out int cents)
    {
        var isDecimal = TryParseDecimal(cell, out var amount);
        cents = (int)Math.Floor(amount * 100 + 0.5);
        return isDecimal && amount > 0;
    }

    private static bool TryParseCount(ReadOnlySpan<char> cell, out int count)
    {
        count = 0;
        var digits = 0;
        foreach (var c in cell)
        {
            if (char.IsAsciiDigit(c))
            {
                if (++digits > 9) return false;
                count = count * 10 + (c - '0');
            }
            else if (c is not (' ' or ',' or '\''))
            {
                return false;
            }
        }
        return digits > 0;
    }

    private static bool TryParseSize(ReadOnlySpan<char> cell, out (int Width, int Height) size)
    {
        size = default;
        var x = cell.IndexOfAny('x', 'X');
        return x >= 0 && TryParseCount(cell[..x], out size.Width) && TryParseCount(cell[(x + 1)..], out size.Height);
    }

    private static bool TryParseHours(ReadOnlySpan<char> cell, out (int Open, int Close) hours)
    {
        hours = (0, 24);
        if (cell is "24h") return true;
        var dash = cell.IndexOf('-');
        return dash >= 0 && TryParseHour(cell[..dash], out hours.Open) && TryParseHour(cell[(dash + 1)..], out hours.Close)
            && hours.Open < hours.Close && hours.Close <= 24;
    }

    private static bool TryParseHour(ReadOnlySpan<char> text, out int hour) =>
        TryParseCount(text.EndsWith(":00") ? text[..^3] : text, out hour);

    private static bool TryParseTags(ReadOnlySpan<char> cell, out List<string> tags)
    {
        tags = [];
        foreach (var part in cell.Split('|'))
        {
            var tag = cell[part].Trim().ToString().ToLowerInvariant();
            if (tag.Length == 0 || tags.Contains(tag)) continue;
            if (!Tags.Contains(tag)) return false;
            tags.Add(tag);
        }
        tags.Sort(StringComparer.Ordinal);
        return true;
    }
}

/// <summary>The partner's file, with every kind of mess.</summary>
/// <param name="Starts">Where each frame's first row starts.</param>
internal sealed record Feed(string Text, int[] Starts)
{
    /// <summary>By column.</summary>
    private static readonly string[] InvalidCells = ["SCR-12A4", " ", "XX", " ", "91.5", "n/a", "billboard", "1080*1920", "-1.50", "12k", "22:00-06:00", "food|disco"];

    public static Feed Make()
    {
        var rng = new Rng(77);
        var pool = Pool.Make(20_000, 2);
        var text = new StringBuilder();
        var starts = new int[pool.Length];
        for (var i = 0; i < pool.Length; i++)
        {
            starts[i] = text.Length;
            text.Append(WriteRow(pool[i], rng));
            if (rng.Below(25) == 0) text.Append(WriteRow(pool[rng.Below(i + 1)], rng));
            if (rng.Below(50) == 0) text.Append(Pick(rng, "\n", "  \r\n"));
        }
        text.Append("SCR-999999,\"Harbour Street 1");
        return new Feed(text.ToString(), starts);
    }

    private static string WriteRow(Screen s, Rng rng)
    {
        var values = WriteValues(s, rng);
        var cells = new List<string>();
        for (var column = 0; column < values.Length; column++) cells.Add(WriteCell(values[column], InvalidCells[column], rng));
        switch (rng.Below(400))
        {
            case 0:
                cells.RemoveAt(cells.Count - 1);
                break;
            case 1:
                cells.Add("x");
                break;
            case 2:
                cells[(int)Column.Name] = "\"Old\" Town Hall";
                break;
        }
        return string.Join(',', cells) + Pick(rng, "\n", "\r\n", "\r\n");
    }

    private static string[] WriteValues(Screen s, Rng rng)
    {
        var isLower = rng.Below(10) == 0;
        var point = Pick(rng, ",", ".", ".");
        var country = s.Country == "GB" ? "UK" : s.Country;
        return
        [
            isLower ? s.Code.ToLowerInvariant() : s.Code,
            MessyName(s, rng.Below(20)),
            isLower ? country.ToLowerInvariant() : country,
            s.City,
            WriteDecimal((int)Math.Floor(s.Lat * 1e6 + 0.5), 6, point),
            WriteDecimal((int)Math.Floor(s.Lon * 1e6 + 0.5), 6, point),
            MessyVenue(s.Venue, rng.Below(4)),
            Invariant($"{s.Width}{Pick(rng, "x", " X ")}{s.Height}"),
            WriteDecimal(s.FloorCents, 2, point),
            Thousands(s.WeeklyImpressions, Pick(rng, "", ",", " ", "'")),
            MessyHours(s.OpenHour, s.CloseHour, isShort: rng.Below(2) == 0),
            string.Join(Pick(rng, "|", " | "), s.Tags),
        ];
    }

    private static string WriteCell(string value, string invalid, Rng rng)
    {
        var fault = rng.Below(300);
        if (fault == 0) return "";
        var cell = fault == 1 ? invalid : value;
        var style = rng.Below(20);
        if (style < 2 || cell.AsSpan().ContainsAny(',', '"', '\n')) cell = $"\"{cell.Replace("\"", "\"\"")}\"";
        return style is 1 or 2 ? $"  {cell} " : cell;
    }

    private static string Pick(Rng rng, params ReadOnlySpan<string> from) => from[rng.Below(from.Length)];

    /// <summary><paramref name="units"/> as a decimal number with that many places.</summary>
    private static string WriteDecimal(int units, int places, string point)
    {
        var sign = units < 0 ? "-" : "";
        var digits = Math.Abs(units).ToString($"D{places + 1}", CultureInfo.InvariantCulture);
        return $"{sign}{digits[..^places]}{point}{digits[^places..]}";
    }

    private static string Thousands(int n, string separator) =>
        n < 1000 ? n.ToString(CultureInfo.InvariantCulture) : Invariant($"{n / 1000}{separator}{n % 1000:D3}");

    private static string MessyName(Screen s, int style) => style switch
    {
        0 or 1 => $"{s.Name}, \"The {s.City}\" side",
        2 => $"{s.Name}   rear",
        3 => $"{s.Name}\nLevel 2",
        _ => s.Name,
    };

    private static string MessyVenue(string venue, int style) => style switch
    {
        0 => venue.ToUpperInvariant(),
        1 => venue.Replace('_', ' '),
        2 => venue.Replace('_', '-'),
        _ => venue,
    };

    private static string MessyHours(int open, int close, bool isShort) => (isShort, open) switch
    {
        (false, _) => Invariant($"{open:D2}:00-{close}:00"),
        (true, 0) => "24h",
        _ => Invariant($"{open}-{close}"),
    };
}

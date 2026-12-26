using System.Globalization;

internal enum Status { Ok, Failed, Skipped }

/// <summary>One line of the log. The names are slices of it.</summary>
internal readonly ref struct Play
{
    private const int FieldCount = 6;

    public required int Hour { get; init; }
    public required ReadOnlySpan<char> Screen { get; init; }
    public required ReadOnlySpan<char> Campaign { get; init; }
    public required int ShownMs { get; init; }
    public required int LoadMs { get; init; }
    public required Status Status { get; init; }

    public static bool TryParse(ReadOnlySpan<char> line, out Play play)
    {
        play = default;
        // One more than there should be, so that too many show.
        var fields = new Range[FieldCount + 1];
        if (line.Split(fields, ' ') != FieldCount) return false;
        var time = line[fields[0]];
        if (time.Length != 24 || !TryParseWhole(time[11..13], out var hour) || hour > 23) return false;
        if (!TryParseWhole(line[fields[3]], out var shownMs) || !TryParseWhole(line[fields[4]], out var loadMs)) return false;
        Status? status = line[fields[5]] switch
        {
            "ok" => Status.Ok,
            "failed" => Status.Failed,
            "skipped" => Status.Skipped,
            _ => null,
        };
        if (status is null) return false;
        play = new Play
        {
            Hour = hour, Screen = line[fields[1]], Campaign = line[fields[2]], ShownMs = shownMs, LoadMs = loadMs, Status = status.Value,
        };
        return true;
    }

    private static bool TryParseWhole(ReadOnlySpan<char> text, out int value) =>
        int.TryParse(text, NumberStyles.None, CultureInfo.InvariantCulture, out value);
}

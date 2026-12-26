using System.Globalization;
using System.Text;
using FiveHead;

const int DocumentCount = 8;

var documents = Enumerable.Range(1, DocumentCount).Select(seed => Document.Make(new Rng((uint)seed))).ToArray();

Bench.Run(args, i =>
{
    var rng = new Rng((uint)i);
    var hash = new Hash();
    foreach (var text in documents)
    {
        var revised = Document.Revise(rng, text);
        var oldLines = text.Split('\n');
        var newLines = revised.Split('\n');

        var numbers = new Dictionary<string, int>();
        var rounds = Myers.FindRounds(NumberLines(oldLines, numbers), NumberLines(newLines, numbers));
        var hunks = Patch.MakeHunks(Myers.FindChanges(rounds, oldLines.Length, newLines.Length), oldLines, newLines);
        var patch = Encoding.UTF8.GetBytes(Patch.Format(hunks));
        if (string.Join('\n', Patch.Apply(oldLines, hunks)) != revised)
            throw new InvalidOperationException("the patch does not lead to the new version");

        hash.AddInt(rounds.Count);
        foreach (var hunk in hunks)
        {
            hash.AddInt(hunk.OldStart);
            hash.AddInt(hunk.OldCount);
            hash.AddInt(hunk.NewStart);
            hash.AddInt(hunk.NewCount);
        }
        hash.AddInt(patch.Length);
        if (i % 8 == 7) hash.AddBytes(patch);
    }
    return hash.Value;
});

// Equal lines get equal numbers.
static int[] NumberLines(string[] lines, Dictionary<string, int> numbers)
{
    var numbered = new int[lines.Length];
    for (var n = 0; n < lines.Length; n++)
    {
        if (!numbers.TryGetValue(lines[n], out var number))
        {
            number = numbers.Count;
            numbers.Add(lines[n], number);
        }
        numbered[n] = number;
    }
    return numbered;
}

internal static class Document
{
    private const int Lines = 3000;

    private static readonly string[] Words = [
        "screen", "loop", "slot", "region", "street", "floor", "price", "window", "hour", "day", "list", "map",
        "when", "then", "else", "return", "set", "get", "from", "to", "count", "limit", "first", "last",
    ];

    public static string Make(Rng rng) => string.Join('\n', Enumerable.Range(0, Lines).Select(_ => DrawLine(rng)));

    public static string Revise(Rng rng, string text)
    {
        var lines = text.Split('\n');
        var revised = new List<string>();
        for (var at = 0; at < lines.Length; at++)
        {
            var fate = rng.Below(100);
            if (fate < 3) continue;
            if (fate == 9)
            {
                at += rng.Below(20);
                continue;
            }
            var fresh = fate switch
            {
                < 9 => 1,
                10 => 1 + rng.Below(20),
                _ => 0,
            };
            for (var n = 0; n < fresh; n++) revised.Add(DrawLine(rng));
            if (fate >= 6) revised.Add(lines[at]);
        }
        return string.Join('\n', revised);
    }

    private static string DrawLine(Rng rng)
    {
        var indent = new string(' ', 2 * rng.Below(4));
        return rng.Below(10) switch
        {
            0 => "",
            1 => indent + "}",
            _ => indent + string.Join(' ', Enumerable.Range(0, 2 + rng.Below(6)).Select(_ => Words[rng.Below(Words.Length)])),
        };
    }
}

/// <summary>The old lines from <c>OldStart</c> up to <c>OldEnd</c> give way to those new ones.</summary>
internal readonly record struct Change(int OldStart, int OldEnd, int NewStart, int NewEnd);

/// <summary>How far each diagonal <c>k = x - y</c> got in the old version; diagonal 0 is in the middle.</summary>
internal sealed class Reach(int centre, int[] furthest)
{
    public Reach(int centre) : this(centre, new int[2 * centre + 1]) { }

    public int this[int k]
    {
        get => furthest[centre + k];
        set => furthest[centre + k] = value;
    }

    /// <summary>A copy of the diagonals from <c>-d</c> to <c>d</c>.</summary>
    public Reach Window(int d) => new(d, furthest[(centre - d)..(centre + d + 1)]);

    /// <summary>Whether the best way to diagonal k in round d adds a line, coming from <c>k + 1</c>.</summary>
    public bool ComesByAdding(int k, int d) => k == -d || (k != d && this[k - 1] < this[k + 1]);
}

/// <summary>Myers' greedy algorithm.</summary>
internal static class Myers
{
    /// <summary>For each round but the last, how far the diagonals got.</summary>
    public static List<Reach> FindRounds(int[] oldLines, int[] newLines)
    {
        var rounds = new List<Reach>();
        var reach = new Reach(oldLines.Length + newLines.Length + 1);
        for (var d = 0; ; d++)
        {
            for (var k = -d; k <= d; k += 2)
            {
                var x = reach.ComesByAdding(k, d) ? reach[k + 1] : reach[k - 1] + 1;
                var y = x - k;
                while (x < oldLines.Length && y < newLines.Length && oldLines[x] == newLines[y])
                {
                    x++;
                    y++;
                }
                reach[k] = x;
                if (x >= oldLines.Length && y >= newLines.Length) return rounds;
            }
            rounds.Add(reach.Window(d));
        }
    }

    /// <summary>Follows the rounds back from the end of both versions.</summary>
    public static List<Change> FindChanges(List<Reach> rounds, int oldLength, int newLength)
    {
        var changes = new List<Change>();
        var k = oldLength - newLength;
        for (var d = rounds.Count; d > 0; d--)
        {
            var reach = rounds[d - 1];
            var isAdded = reach.ComesByAdding(k, d);
            k += isAdded ? 1 : -1;
            var (oldStart, newStart) = (reach[k], reach[k] - k);
            var (oldEnd, newEnd) = isAdded ? (oldStart, newStart + 1) : (oldStart + 1, newStart);
            if (changes.Count > 0 && changes[^1].OldStart == oldEnd && changes[^1].NewStart == newEnd)
                changes[^1] = changes[^1] with { OldStart = oldStart, NewStart = newStart };
            else
                changes.Add(new Change(oldStart, oldEnd, newStart, newEnd));
        }
        changes.Reverse();
        return changes;
    }
}

internal enum LineKind
{
    Keep = ' ',
    Drop = '-',
    Add = '+',
}

internal readonly record struct HunkLine(LineKind Kind, string Text);

internal sealed record Hunk(int OldStart, int OldCount, int NewStart, int NewCount, List<HunkLine> Lines);

internal static class Patch
{
    private const int Context = 3;

    public static List<Hunk> MakeHunks(List<Change> changes, string[] oldLines, string[] newLines)
    {
        var hunks = new List<Hunk>();
        var start = 0;
        for (var n = 1; n <= changes.Count; n++)
        {
            if (n < changes.Count && changes[n].OldStart - changes[n - 1].OldEnd <= 2 * Context) continue;
            hunks.Add(MakeHunk(changes[start..n], oldLines, newLines));
            start = n;
        }
        return hunks;
    }

    private static Hunk MakeHunk(List<Change> changes, string[] oldLines, string[] newLines)
    {
        var lines = new List<HunkLine>();
        var before = Math.Min(changes[0].OldStart, Context);
        var oldStart = changes[0].OldStart - before;
        var at = oldStart;
        var (dropped, added) = (0, 0);
        foreach (var change in changes)
        {
            AddLines(LineKind.Keep, oldLines, at, change.OldStart);
            AddLines(LineKind.Drop, oldLines, change.OldStart, change.OldEnd);
            AddLines(LineKind.Add, newLines, change.NewStart, change.NewEnd);
            dropped += change.OldEnd - change.OldStart;
            added += change.NewEnd - change.NewStart;
            at = change.OldEnd;
        }
        AddLines(LineKind.Keep, oldLines, at, Math.Min(at + Context, oldLines.Length));
        return new Hunk(oldStart, lines.Count - added, changes[0].NewStart - before, lines.Count - dropped, lines);

        void AddLines(LineKind kind, string[] from, int start, int end)
        {
            for (var n = start; n < end; n++) lines.Add(new HunkLine(kind, from[n]));
        }
    }

    public static string Format(List<Hunk> hunks)
    {
        var text = new StringBuilder();
        foreach (var hunk in hunks)
        {
            text.Append(CultureInfo.InvariantCulture, $"@@ -{hunk.OldStart + 1},{hunk.OldCount} +{hunk.NewStart + 1},{hunk.NewCount} @@\n");
            foreach (var line in hunk.Lines) text.Append((char)line.Kind).Append(line.Text).Append('\n');
        }
        return text.ToString();
    }

    public static List<string> Apply(string[] oldLines, List<Hunk> hunks)
    {
        var result = new List<string>();
        var at = 0;
        foreach (var hunk in hunks)
        {
            result.AddRange(oldLines.AsSpan(at..hunk.OldStart));
            at = hunk.OldStart;
            foreach (var line in hunk.Lines)
            {
                if (line.Kind != LineKind.Add)
                {
                    if (at == oldLines.Length || oldLines[at] != line.Text)
                        throw new InvalidOperationException($"the patch does not fit at line {at + 1}");
                    at++;
                }
                if (line.Kind != LineKind.Drop) result.Add(line.Text);
            }
        }
        result.AddRange(oldLines.AsSpan(at));
        return result;
    }
}

using System.Globalization;
using System.Text;

internal sealed class Search
{
    private static readonly string[] Words = ["battery", "error", "offline", "overheated", "reboot", "retry", "signature", "timeout"];

    private readonly List<string> found = [];
    /// <summary>One per word.</summary>
    private readonly WordCount[] counts = [.. Words.Select(_ => new WordCount())];
    private int files;
    private int binary;

    private sealed class WordCount
    {
        public int Times { get; set; }
        public int Files { get; set; }
    }

    public void AddFile(string path, byte[] content)
    {
        if (content.AsSpan().Contains((byte)0))
        {
            binary++;
            return;
        }
        files++;
        var inFile = new int[Words.Length];
        var text = Encoding.UTF8.GetString(content).AsSpan();
        var number = 0;
        foreach (var range in text.Split('\n'))
        {
            var line = text[range];
            number++;
            var isFound = false;
            for (var w = 0; w < Words.Length; w++)
            {
                var times = CountWord(line, Words[w]);
                inFile[w] += times;
                isFound |= times > 0;
            }
            if (isFound) found.Add(string.Create(CultureInfo.InvariantCulture, $"{path}:{number}: {line}"));
        }
        foreach (var (count, times) in counts.Zip(inFile))
        {
            if (times == 0) continue;
            count.Times += times;
            count.Files++;
        }
    }

    public string Report()
    {
        var report = new StringBuilder();
        foreach (var line in found) report.Append(line).Append('\n');
        report.Append('\n');
        foreach (var (word, count) in Words.Zip(counts))
        {
            report.Append(CultureInfo.InvariantCulture, $"{word,-10} {count.Times,6} times in {count.Files} files\n");
        }
        report.Append(CultureInfo.InvariantCulture, $"{files} files searched, {binary} binary, {found.Count} lines found\n");
        return report.ToString();
    }

    /// <summary>How often the word stands alone in the line.</summary>
    private static int CountWord(ReadOnlySpan<char> line, string word)
    {
        var count = 0;
        var from = 0;
        while (line[from..].IndexOf(word, StringComparison.Ordinal) is >= 0 and var at)
        {
            var start = from + at;
            var end = start + word.Length;
            if ((start == 0 || !IsWordChar(line[start - 1])) && (end == line.Length || !IsWordChar(line[end]))) count++;
            from = end;
        }
        return count;
    }

    private static bool IsWordChar(char c) => char.IsAsciiLetterOrDigit(c) || c == '_';
}

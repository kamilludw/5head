using System.Text;

if (args is not [var path, ..])
{
    Console.Error.WriteLine("usage: cli-log <file>");
    return 1;
}
try
{
    var summary = new Summary();
    foreach (var line in File.ReadLines(path)) summary.Add(line);
    // Console.Out flushes every 256 characters.
    using var output = Console.OpenStandardOutput();
    output.Write(Encoding.UTF8.GetBytes(summary.Report()));
    return 0;
}
catch (Exception e) when (e is IOException or UnauthorizedAccessException)
{
    Console.Error.WriteLine(e.Message);
    return 1;
}

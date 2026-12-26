using System.Text;

if (args is not [var root, ..])
{
    Console.Error.WriteLine("usage: cli-search <directory>");
    return 1;
}
try
{
    var search = new Search();
    foreach (var path in ListFiles(root)) search.AddFile(path, File.ReadAllBytes(Path.Join(root, path)));
    // Console.Out flushes every 256 characters.
    using var output = Console.OpenStandardOutput();
    output.Write(Encoding.UTF8.GetBytes(search.Report()));
    return 0;
}
catch (Exception e) when (e is IOException or UnauthorizedAccessException)
{
    Console.Error.WriteLine(e.Message);
    return 1;
}

// Paths below the root, sorted.
static List<string> ListFiles(string root)
{
    // A name that starts with a dot is what .NET calls hidden on Unix; a reparse point is a symbolic link.
    var options = new EnumerationOptions
    {
        RecurseSubdirectories = true, IgnoreInaccessible = false, AttributesToSkip = FileAttributes.Hidden | FileAttributes.ReparsePoint,
    };
    var files = Directory.EnumerateFiles(root, "*", options).Select(path => Path.GetRelativePath(root, path)).ToList();
    files.Sort(StringComparer.Ordinal);
    return files;
}

if (args is not [var name, ..])
{
    Console.Error.WriteLine("usage: cli-hello <name>");
    return 1;
}
Console.WriteLine($"hello {name}");
return 0;

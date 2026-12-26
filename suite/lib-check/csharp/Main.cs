using FiveHead;

Bench.Run(args, i =>
{
    var hash = new Hash();
    var rng = new Rng((uint)i);
    for (var n = 0; n < 20_000; n++)
    {
        var x = (rng.Float() - 0.5) * 40;
        hash.AddFloat(Maths.Sin(x));
        hash.AddFloat(Maths.Cos(x));
        hash.AddFloat(Maths.Exp(x));
        hash.AddFloat(Maths.Ln(Math.Abs(x) + 1e-9));
    }
    var bytes = new byte[rng.Below(1000)];
    for (var j = 0; j < bytes.Length; j++) bytes[j] = (byte)rng.Below(256);
    hash.AddBytes(bytes);
    foreach (var screen in Pool.Make(2000, (uint)i))
    {
        Pool.HashScreen(hash, screen);
        foreach (var n in Pool.HourlyImpressions(screen)) hash.AddInt(n);
    }
    return hash.Value;
});

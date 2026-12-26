using FiveHead;

var pool = Pool.Make(1000, 1);

Bench.Run(args, i =>
{
    var rng = new Rng((uint)i);
    var image = Scene.Draw(rng, pool[rng.Below(pool.Length)]).Shrink(800, 450);
    var lines = image.Scanlines();
    var hash = new Hash();
    hash.Add(Checksums.Adler32(lines, 1 + image.Width * 4));
    hash.Add(Checksums.Crc32(lines));
    return hash.Value;
});

internal static class Scene
{
    private const int Width = 1280;
    private const int Height = 720;

    private static readonly Colour White = new(255, 255, 255, 255);
    private static readonly Colour Ink = new(24, 26, 38, 255);
    private static readonly Colour Red = new(214, 30, 48, 240);
    private static readonly Colour Shade = new(0, 0, 0, 150);
    private static readonly string[] Products = ["UMBRELLA", "RAIN COAT", "BOOTS & CO", "SUN CREAM", "THERMOS", "EARBUDS", "SCARF", "LEMONADE"];

    public static Canvas Draw(Rng rng, Screen screen)
    {
        // Arguments are evaluated from left to right, which is the order of the draws.
        var canvas = new Canvas(Width, Height);
        canvas.FillGradient(DrawColour(rng, 255), DrawColour(rng, 255), rng.Below(4), 1 + rng.Below(3));
        for (var n = 0; n < 16; n++)
        {
            var circle = RoundedRect.Circle(rng.Below(Width), rng.Below(Height), 20 + rng.Below(180));
            var alpha = 20 + rng.Below(60);
            canvas.FillRect(circle, DrawColour(rng, alpha));
        }
        var city = screen.City.ToUpperInvariant();
        canvas.DrawText(66, 46, 8, city, Shade);
        canvas.DrawText(60, 40, 8, city, White);
        for (var n = 0; n < 3; n++) DrawCard(canvas, rng, 60 + n * 400, 150 + rng.Below(30));
        canvas.FillRect(new RoundedRect(40, 640, Width - 80, 50, 12), Shade);
        canvas.DrawText(60, 655, 3, $"{screen.Name.ToUpperInvariant()} - {screen.Code} - OPEN {screen.OpenHour}-{screen.CloseHour}!", White);
        return canvas;
    }

    private static void DrawCard(Canvas canvas, Rng rng, int x, int y)
    {
        var card = new RoundedRect(x, y, 360, 420, 8 + rng.Below(40));
        var accent = DrawColour(rng, 255);
        canvas.DropShadow(card with { X = x + 8, Y = y + 12 }, 6 + rng.Below(12), Shade);
        canvas.FillRect(card, White with { A = 225 });
        canvas.FillRect(new RoundedRect(x + 30, y + 90, 300, 160, 16), accent);
        canvas.DrawText(x + 30, y + 40, 5, Products[rng.Below(8)], Ink);
        canvas.DrawText(x + 30, y + 280, 8, $"€{1 + rng.Below(99)}.{10 + rng.Below(90)}", Ink);
        canvas.DrawText(x + 30, y + 365, 3, $"ONLY {1 + rng.Below(20)} LEFT", accent);
        canvas.FillRect(RoundedRect.Circle(x + 325, y + 220, 55), Red);
        canvas.DrawText(x + 279, y + 206, 4, $"-{10 + rng.Below(80)}%", White);
    }

    private static Colour DrawColour(Rng rng, int alpha) => new((byte)rng.Below(256), (byte)rng.Below(256), (byte)rng.Below(256), (byte)alpha);
}

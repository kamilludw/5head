using FiveHead;

internal static class Log
{
    public const int Blocks = 600;
    public const int BlockLines = 500;
    public const int Campaigns = 400;

    public static string CampaignName(int n) => $"cmp-{n:D3}";

    public static uint Sign(string screen, string campaign, int time, int shownMs)
    {
        var hash = new Hash();
        hash.AddString(screen);
        hash.AddString(campaign);
        hash.AddInt(time);
        hash.AddInt(shownMs);
        return hash.Value;
    }

    public static string FormatSignature(uint signature) => $"{signature:x8}";

    /// <summary>Blocks of lines, as text.</summary>
    public static string[] Make(Screen[] screens)
    {
        var rng = new Rng(3);
        var time = 1_790_000_000;
        var blocks = new string[Blocks];
        var lines = new string[BlockLines];
        for (var b = 0; b < blocks.Length; b++)
        {
            for (var n = 0; n < lines.Length; n++) lines[n] = MakeLine();
            blocks[b] = string.Join('\n', lines);
        }
        return blocks;

        string MakeLine()
        {
            time += rng.Below(6);
            var u = rng.Float();
            var screen = screens[(int)(u * u * screens.Length)].Code;
            var campaign = CampaignName(rng.Below(Campaigns));
            var shownMs = 1000 + rng.Below(14_000);
            var status = rng.Below(50) == 0 ? "failed" : "ok";
            var damage = rng.Below(60);
            if (damage == 2) screen = "SCR-999999";
            var signature = Sign(screen, campaign, time, shownMs);
            if (damage == 1) signature ^= 1;
            var line = $"{time}|{screen}|{campaign}|{shownMs}|{status}|{FormatSignature(signature)}";
            return damage == 0 ? line[..rng.Below(line.Length)] : line;
        }
    }
}

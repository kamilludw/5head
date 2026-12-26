internal readonly record struct Colour(byte R, byte G, byte B, byte A);

internal readonly record struct RoundedRect(int X, int Y, int Width, int Height, int Radius)
{
    public static RoundedRect Circle(int centreX, int centreY, int radius) => new(centreX - radius, centreY - radius, 2 * radius, 2 * radius, radius);

    /// <summary>How many pixels the rounded corners take from either end of a row.</summary>
    public int CornerInset(int row)
    {
        // Twice the distance between the centres of the row and of the corner's circle.
        var distance = Math.Max(2 * (Radius - row) - 1, 2 * (row - Height + Radius) + 1);
        if (distance < 0) return 0;
        var chord = Math.Sqrt(4 * Radius * Radius - distance * distance);
        return (int)Math.Ceiling(Radius - chord / 2 - 0.5);
    }
}

internal sealed class Canvas(int width, int height)
{
    /// <summary>RGBA, row by row.</summary>
    private readonly byte[] pixels = new byte[width * height * 4];

    public int Width => width;

    public void FillGradient(Colour from, Colour to, int dx, int dy)
    {
        var length = width * dx + height * dy;
        var stepX = (dx << 24) / length;
        var stepY = (dy << 24) / length;
        for (var y = 0; y < height; y++)
        {
            for (var x = 0; x < width; x++)
            {
                var t = (x * stepX + y * stepY) >> 8;
                var pixel = pixels.AsSpan((y * width + x) * 4, 4);
                pixel[0] = Mix(from.R, to.R, t);
                pixel[1] = Mix(from.G, to.G, t);
                pixel[2] = Mix(from.B, to.B, t);
                pixel[3] = 255;
            }
        }

        static byte Mix(byte from, byte to, int t) => (byte)(from + ((to - from) * t >> 16));
    }

    public void FillRect(RoundedRect rect, Colour colour)
    {
        for (var row = 0; row < rect.Height; row++)
        {
            var inset = rect.CornerInset(row);
            FillSpan(rect.Y + row, rect.X + inset, rect.X + rect.Width - inset, colour);
        }
    }

    public void DrawText(int x, int y, int scale, string text, Colour colour)
    {
        var left = x;
        foreach (var c in text)
        {
            var glyph = Font.Glyph(c);
            for (var row = 0; row < glyph.Length; row++)
            {
                for (var column = 0; column < 5; column++)
                {
                    if ((glyph[row] >> (4 - column) & 1) == 0) continue;
                    var from = left + column * scale;
                    for (var line = 0; line < scale; line++) FillSpan(y + row * scale + line, from, from + scale, colour);
                }
            }
            left += 6 * scale;
        }
    }

    public void DropShadow(RoundedRect rect, int blur, Colour colour)
    {
        var margin = 2 * blur;
        var mask = Shadow.BlurredMask(rect, blur, margin);
        var maskWidth = rect.Width + 2 * margin;
        var maskHeight = rect.Height + 2 * margin;
        var (left, top) = (rect.X - margin, rect.Y - margin);
        for (var py = Math.Max(top, 0); py < Math.Min(top + maskHeight, height); py++)
        {
            for (var px = Math.Max(left, 0); px < Math.Min(left + maskWidth, width); px++)
            {
                var coverage = mask[(py - top) * maskWidth + px - left];
                Blend(pixels.AsSpan((py * width + px) * 4, 4), colour, Over255(coverage * colour.A));
            }
        }
    }

    /// <summary>The new size must be smaller than this one in both directions.</summary>
    public Canvas Shrink(int newWidth, int newHeight)
    {
        var result = new Canvas(newWidth, newHeight);
        var stride = width * 4;
        var stepX = (width << 16) / newWidth;
        var stepY = (height << 16) / newHeight;
        var offset = 0;
        for (var y = 0; y < newHeight; y++)
        {
            var sourceY = y * stepY + ((stepY - 65_536) >> 1);
            var weightY = sourceY >> 8 & 255;
            var row = (sourceY >> 16) * stride;
            for (var x = 0; x < newWidth; x++)
            {
                var sourceX = x * stepX + ((stepX - 65_536) >> 1);
                var weightX = sourceX >> 8 & 255;
                var at = row + (sourceX >> 16) * 4;
                for (var channel = at; channel < at + 4; channel++)
                {
                    var above = pixels[channel] * (256 - weightX) + pixels[channel + 4] * weightX;
                    var below = pixels[channel + stride] * (256 - weightX) + pixels[channel + stride + 4] * weightX;
                    result.pixels[offset++] = (byte)((above * (256 - weightY) + below * weightY + 32_768) >> 16);
                }
            }
        }
        return result;
    }

    /// <summary>The image as PNG stores it before compression: each row after a byte that says it is not filtered.</summary>
    public byte[] Scanlines()
    {
        var stride = width * 4;
        var lines = new byte[(stride + 1) * height];
        for (var y = 0; y < height; y++) pixels.AsSpan(y * stride, stride).CopyTo(lines.AsSpan(y * (stride + 1) + 1));
        return lines;
    }

    private void FillSpan(int y, int from, int to, Colour colour)
    {
        if (y < 0 || y >= height) return;
        for (var x = Math.Max(from, 0); x < Math.Min(to, width); x++) Blend(pixels.AsSpan((y * width + x) * 4, 4), colour, colour.A);
    }

    private static void Blend(Span<byte> pixel, Colour colour, int alpha)
    {
        pixel[0] = (byte)Over255(colour.R * alpha + pixel[0] * (255 - alpha));
        pixel[1] = (byte)Over255(colour.G * alpha + pixel[1] * (255 - alpha));
        pixel[2] = (byte)Over255(colour.B * alpha + pixel[2] * (255 - alpha));
    }

    /// <summary>x / 255 rounded to the nearest integer, for the products of two bytes.</summary>
    private static int Over255(int x) => (x + 128 + ((x + 128) >> 8)) >> 8;
}

internal static class Shadow
{
    public static byte[] BlurredMask(RoundedRect rect, int blur, int margin)
    {
        var width = rect.Width + 2 * margin;
        var mask = new byte[width * (rect.Height + 2 * margin)];
        for (var row = 0; row < rect.Height; row++)
        {
            var inset = rect.CornerInset(row);
            mask.AsSpan((row + margin) * width + margin + inset, rect.Width - 2 * inset).Fill(255);
        }
        var rowsDone = new byte[mask.Length];
        for (var pass = 0; pass < 2; pass++)
        {
            BlurRows(mask, rowsDone, width, blur);
            BlurColumns(rowsDone, mask, width, blur);
        }
        return mask;
    }

    private static void BlurRows(byte[] sources, byte[] targets, int width, int radius)
    {
        var reciprocal = 65_536 / (2 * radius + 1);
        for (var row = 0; row < sources.Length; row += width)
        {
            var source = sources.AsSpan(row, width);
            var target = targets.AsSpan(row, width);
            var sum = 0;
            foreach (var value in source[..radius]) sum += value;
            for (var x = 0; x < width; x++)
            {
                if (x + radius < width) sum += source[x + radius];
                if (x > radius) sum -= source[x - radius - 1];
                target[x] = (byte)((sum * reciprocal + 32_768) >> 16);
            }
        }
    }

    /// <summary>Keeps one running sum per column, so that memory is read row by row.</summary>
    private static void BlurColumns(byte[] source, byte[] target, int width, int radius)
    {
        var reciprocal = 65_536 / (2 * radius + 1);
        var reach = radius * width;
        var sums = new int[width];
        for (var i = 0; i < reach; i++) sums[i % width] += source[i];
        for (var row = 0; row < source.Length; row += width)
        {
            for (var x = 0; x < width; x++)
            {
                if (row + reach < source.Length) sums[x] += source[row + reach + x];
                if (row > reach) sums[x] -= source[row - reach - width + x];
                target[row + x] = (byte)((sums[x] * reciprocal + 32_768) >> 16);
            }
        }
    }
}

internal static class Checksums
{
    private static readonly uint[] CrcTable = MakeCrcTable();

    /// <param name="lineLength">Must stay below 3800, or the sums outgrow 31 bits before they are reduced.</param>
    public static uint Adler32(ReadOnlySpan<byte> bytes, int lineLength)
    {
        var (a, b) = (1u, 0u);
        for (var line = 0; line < bytes.Length; line += lineLength)
        {
            foreach (var value in bytes.Slice(line, lineLength))
            {
                a += value;
                b += a;
            }
            a %= 65_521;
            b %= 65_521;
        }
        return b << 16 | a;
    }

    public static uint Crc32(ReadOnlySpan<byte> bytes)
    {
        var crc = uint.MaxValue;
        foreach (var value in bytes) crc = CrcTable[(byte)crc ^ value] ^ crc >> 8;
        return ~crc;
    }

    private static uint[] MakeCrcTable()
    {
        var table = new uint[256];
        for (var n = 0u; n < table.Length; n++)
        {
            var c = n;
            for (var bit = 0; bit < 8; bit++) c = (c & 1) == 1 ? 0xedb88320 ^ c >> 1 : c >> 1;
            table[n] = c;
        }
        return table;
    }
}

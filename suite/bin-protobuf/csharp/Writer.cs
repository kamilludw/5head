using System.Buffers.Binary;
using System.Text;

internal enum Wire { Varint = 0, Fixed64 = 1, Bytes = 2, Fixed32 = 5 }

internal sealed class Writer
{
    private byte[] bytes = new byte[512];
    private int size;

    public Span<byte> Written => bytes.AsSpan(0, size);

    public void Int(int field, ulong n)
    {
        if (n == 0) return;
        Tag(field, Wire.Varint);
        Varint(n);
    }

    /// <summary>Zigzag.</summary>
    public void Signed(int field, long n) => Int(field, (ulong)(n < 0 ? -2 * n - 1 : 2 * n));

    public void Bool(int field, bool value) => Int(field, value ? 1u : 0u);

    public void Double(int field, double x)
    {
        if (x == 0) return;
        Tag(field, Wire.Fixed64);
        BinaryPrimitives.WriteDoubleLittleEndian(Take(8), x);
    }

    public void Fixed32(int field, uint n)
    {
        if (n == 0) return;
        Tag(field, Wire.Fixed32);
        BinaryPrimitives.WriteUInt32LittleEndian(Take(4), n);
    }

    public void Text(int field, string text)
    {
        if (text.Length > 0) TextElement(field, text);
    }

    /// <summary>Written even if empty.</summary>
    public void TextElement(int field, string text)
    {
        var start = Open(field);
        Encoding.UTF8.GetBytes(text, Take(Encoding.UTF8.GetByteCount(text)));
        Close(start);
    }

    public void Blob(int field, byte[] blob)
    {
        if (blob.Length == 0) return;
        var start = Open(field);
        blob.CopyTo(Take(blob.Length));
        Close(start);
    }

    public void Packed(int field, List<ulong> numbers)
    {
        if (numbers.Count == 0) return;
        var start = Open(field);
        foreach (var n in numbers) Varint(n);
        Close(start);
    }

    /// <summary>Starts something nested; returns where its content starts, for <see cref="Close"/>.</summary>
    public int Open(int field)
    {
        Tag(field, Wire.Bytes);
        Take(1);
        return size;
    }

    /// <summary>Puts the length in front, for which <see cref="Open"/> has kept one byte free.</summary>
    public void Close(int start)
    {
        var length = size - start;
        var extra = 0;
        while (length >> (7 * extra) > 127) extra++;
        if (extra > 0)
        {
            Take(extra);
            bytes.AsSpan(start, length).CopyTo(bytes.AsSpan(start + extra));
        }
        var at = start - 1;
        for (; length > 127; length >>= 7) bytes[at++] = (byte)(length | 128);
        bytes[at] = (byte)length;
    }

    private void Tag(int field, Wire wire) => Varint((ulong)(field << 3 | (int)wire));

    private void Varint(ulong n)
    {
        for (; n > 127; n >>= 7) Add((byte)(n | 128));
        Add((byte)n);
    }

    private void Add(byte value)
    {
        if (size == bytes.Length) Grow(1);
        bytes[size++] = value;
    }

    /// <summary>The next bytes, for the caller to fill.</summary>
    private Span<byte> Take(int count)
    {
        if (size + count > bytes.Length) Grow(count);
        size += count;
        return bytes.AsSpan(size - count, count);
    }

    private void Grow(int count) => Array.Resize(ref bytes, Math.Max(2 * bytes.Length, size + count));
}

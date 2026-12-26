using System.Buffers.Binary;
using System.Text;
using System.Text.Unicode;

internal enum Fault { Truncated = 1, Varint, Tag, Text, Double }

internal sealed class DecodeException(Fault fault) : Exception($"cannot decode: {fault}")
{
    public Fault Fault { get; } = fault;
}

internal ref struct Reader(ReadOnlySpan<byte> bytes)
{
    private const int MaxVarintSize = 8;
    private const ulong MaxInt = (1UL << 53) - 1;

    private ReadOnlySpan<byte> rest = bytes;

    /// <summary>The field and wire type of the next value; false at the end.</summary>
    public bool TryReadTag(out (ulong Field, Wire Wire) tag)
    {
        tag = default;
        if (rest.IsEmpty) return false;
        var n = Varint();
        if (n < 8) throw new DecodeException(Fault.Tag);
        tag = (n >> 3, (Wire)(n & 7));
        return true;
    }

    public ulong Varint()
    {
        var value = 0UL;
        for (var n = 0; n < MaxVarintSize; n++)
        {
            var next = Take(1)[0];
            value |= (ulong)(next & 127) << (7 * n);
            if (next < 128) return value <= MaxInt ? value : throw new DecodeException(Fault.Varint);
        }
        throw new DecodeException(Fault.Varint);
    }

    /// <summary>Zigzag.</summary>
    public long Signed()
    {
        var n = (long)Varint();
        return n >> 1 ^ -(n & 1);
    }

    public bool Bool() => Varint() != 0;

    public double Double()
    {
        var x = BinaryPrimitives.ReadDoubleLittleEndian(Take(8));
        return double.IsFinite(x) ? x : throw new DecodeException(Fault.Double);
    }

    public Reader Nested() => new(Blob());

    public ReadOnlySpan<byte> Blob() => Take(Varint());

    public string Text()
    {
        var utf8 = Blob();
        return Utf8.IsValid(utf8) ? Encoding.UTF8.GetString(utf8) : throw new DecodeException(Fault.Text);
    }

    /// <summary>Appends a packed list.</summary>
    public void Packed(List<ulong> numbers)
    {
        var list = Nested();
        while (!list.rest.IsEmpty) numbers.Add(list.Varint());
    }

    public void Skip(Wire wire)
    {
        switch (wire)
        {
            case Wire.Varint:
                Varint();
                break;
            case Wire.Fixed64:
                Take(8);
                break;
            case Wire.Bytes:
                Blob();
                break;
            case Wire.Fixed32:
                Take(4);
                break;
            default:
                throw new DecodeException(Fault.Tag);
        }
    }

    private ReadOnlySpan<byte> Take(ulong size)
    {
        if (size > (ulong)rest.Length) throw new DecodeException(Fault.Truncated);
        var taken = rest[..(int)size];
        rest = rest[(int)size..];
        return taken;
    }
}

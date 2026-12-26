using FiveHead;

const int Digests = 2000;
int[] lengthLimits = [64, 512, 4096, 16_384];
var data = MakeData();

Bench.Run(args, i =>
{
    var rng = new Rng((uint)i);
    var hash = new Hash();
    for (var n = 0; n < Digests; n++)
    {
        var length = rng.Below(lengthLimits[rng.Below(lengthLimits.Length)]);
        var message = DrawSlice(rng, data, length);
        var isSigned = rng.Below(2) == 1;
        hash.AddBytes(isSigned ? HmacSha256(DrawSlice(rng, data, 1 + rng.Below(100)), message) : Digest(message));
    }
    return hash.Value;
});

static byte[] MakeData()
{
    var rng = new Rng(1);
    var data = new byte[1_048_576];
    for (var n = 0; n < data.Length; n++) data[n] = (byte)(rng.Next() >> 24);
    return data;
}

static ReadOnlySpan<byte> DrawSlice(Rng rng, byte[] data, int length) => data.AsSpan(rng.Below(data.Length - length), length);

static byte[] Digest(ReadOnlySpan<byte> message)
{
    var hasher = new Sha256();
    hasher.Update(message);
    return hasher.Digest();
}

static byte[] HmacSha256(ReadOnlySpan<byte> key, ReadOnlySpan<byte> message)
{
    var keyBlock = new byte[Sha256.BlockSize];
    if (key.Length > Sha256.BlockSize) key = Digest(key);
    key.CopyTo(keyBlock);

    var inner = new Sha256();
    inner.Update(Array.ConvertAll(keyBlock, b => (byte)(b ^ 0x36)));
    inner.Update(message);
    var outer = new Sha256();
    outer.Update(Array.ConvertAll(keyBlock, b => (byte)(b ^ 0x5c)));
    outer.Update(inner.Digest());
    return outer.Digest();
}

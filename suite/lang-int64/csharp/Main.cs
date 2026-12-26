using System.Buffers.Binary;
using System.Numerics;
using FiveHead;

const int BufferBytes = 524_288;
const int BlockBytes = 256;
const int NodeCount = 4;

Bench.Run(args, i =>
{
    var random = new SplitMix64((ulong)i);
    var buffer = new byte[BufferBytes];
    for (var at = 0; at < buffer.Length; at += 8) BinaryPrimitives.WriteUInt64LittleEndian(buffer.AsSpan(at), random.Next());

    var hash = new Hash();
    HashBlocks(hash, random, buffer);
    CountKeys(hash, random, buffer);
    MakeIds(hash, random);
    return hash.Value;
});

static void HashBlocks(Hash hash, SplitMix64 random, ReadOnlySpan<byte> buffer)
{
    var digest = 0UL;
    for (var n = 0; n < 8000; n++)
    {
        var word = random.Next();
        digest = Hashes.XxHash64(buffer.Slice(DrawStart(word), (int)(word % BlockBytes)), digest);
        Add64(hash, digest);
    }
}

static void CountKeys(Hash hash, SplitMix64 random, ReadOnlySpan<byte> buffer)
{
    var buckets = new int[64];
    var sum = 0UL;
    for (var n = 0; n < 160_000; n++)
    {
        var word = random.Next();
        var key = Hashes.Fnv1a(buffer.Slice(DrawStart(word), 8 + (int)(word % 24)));
        buckets[key >> 58]++;
        sum += key;
    }
    foreach (var count in buckets) hash.AddInt(count);
    Add64(hash, sum);
}

static void MakeIds(Hash hash, SplitMix64 random)
{
    long[] clockSteps = [-2, 1, 2, 3];
    var makers = new IdMaker[NodeCount];
    for (var node = 0; node < NodeCount; node++) makers[node] = new IdMaker((ulong)node);
    var clock = 1_700_000_000_000UL;
    var ids = new ulong[500_000];
    for (var n = 0; n < ids.Length; n++)
    {
        var word = random.Next();
        if (word >> 51 == 0) clock += (ulong)clockSteps[word >> 2 & 3];
        ids[n] = makers[word & 3].Next(clock);
    }
    Array.Sort(ids);

    var milliseconds = new int[NodeCount];
    var highest = new int[NodeCount];
    var fold = 0UL;
    foreach (var id in ids)
    {
        fold = (fold ^ id) * Hashes.FnvPrime;
        var (node, sequence) = IdMaker.Unpack(id);
        if (sequence == 0) milliseconds[node]++;
        highest[node] = Math.Max(highest[node], sequence);
    }
    Add64(hash, fold);
    for (var node = 0; node < NodeCount; node++)
    {
        hash.AddInt(milliseconds[node]);
        hash.AddInt(highest[node]);
    }
}

static int DrawStart(ulong word) => (int)((word >> 32) % (BufferBytes - BlockBytes));

static void Add64(Hash hash, ulong x)
{
    hash.Add((uint)(x >> 32));
    hash.Add((uint)x);
}

internal sealed class SplitMix64(ulong state)
{
    public ulong Next()
    {
        state += 0x9e3779b97f4a7c15;
        var z = state;
        z = (z ^ z >> 30) * 0xbf58476d1ce4e5b9;
        z = (z ^ z >> 27) * 0x94d049bb133111eb;
        return z ^ z >> 31;
    }
}

internal static class Hashes
{
    public const ulong FnvPrime = 0x100000001b3;
    private const ulong FnvOffset = 0xcbf29ce484222325;

    private const ulong Prime1 = 0x9e3779b185ebca87;
    private const ulong Prime2 = 0xc2b2ae3d27d4eb4f;
    private const ulong Prime3 = 0x165667b19e3779f9;
    private const ulong Prime4 = 0x85ebca77c2b2ae63;
    private const ulong Prime5 = 0x27d4eb2f165667c5;

    public static ulong Fnv1a(ReadOnlySpan<byte> bytes)
    {
        var hash = FnvOffset;
        foreach (var b in bytes) hash = (hash ^ b) * FnvPrime;
        return hash;
    }

    public static ulong XxHash64(ReadOnlySpan<byte> bytes, ulong seed)
    {
        var rest = bytes;
        var hash = seed + Prime5;
        if (rest.Length >= 32)
        {
            var a = seed + Prime1 + Prime2;
            var b = seed + Prime2;
            var c = seed;
            var d = seed - Prime1;
            for (; rest.Length >= 32; rest = rest[32..])
            {
                a = MixLane(a, BinaryPrimitives.ReadUInt64LittleEndian(rest));
                b = MixLane(b, BinaryPrimitives.ReadUInt64LittleEndian(rest[8..]));
                c = MixLane(c, BinaryPrimitives.ReadUInt64LittleEndian(rest[16..]));
                d = MixLane(d, BinaryPrimitives.ReadUInt64LittleEndian(rest[24..]));
            }
            hash = BitOperations.RotateLeft(a, 1) + BitOperations.RotateLeft(b, 7) + BitOperations.RotateLeft(c, 12) + BitOperations.RotateLeft(d, 18);
            hash = MergeLane(MergeLane(MergeLane(MergeLane(hash, a), b), c), d);
        }
        hash += (ulong)bytes.Length;

        for (; rest.Length >= 8; rest = rest[8..])
        {
            hash ^= MixLane(0, BinaryPrimitives.ReadUInt64LittleEndian(rest));
            hash = BitOperations.RotateLeft(hash, 27) * Prime1 + Prime4;
        }
        if (rest.Length >= 4)
        {
            hash ^= BinaryPrimitives.ReadUInt32LittleEndian(rest) * Prime1;
            hash = BitOperations.RotateLeft(hash, 23) * Prime2 + Prime3;
            rest = rest[4..];
        }
        foreach (var b in rest)
        {
            hash ^= b * Prime5;
            hash = BitOperations.RotateLeft(hash, 11) * Prime1;
        }

        hash = (hash ^ hash >> 33) * Prime2;
        hash = (hash ^ hash >> 29) * Prime3;
        return hash ^ hash >> 32;
    }

    private static ulong MixLane(ulong lane, ulong word) => BitOperations.RotateLeft(lane + word * Prime2, 31) * Prime1;

    private static ulong MergeLane(ulong hash, ulong lane) => (hash ^ MixLane(0, lane)) * Prime1 + Prime4;
}

/// <summary>Makes ids that grow with time, and never repeat for a node even if the clock goes back.</summary>
internal sealed class IdMaker(ulong node)
{
    private const int TimeShift = 22;
    private const int NodeShift = 12;
    private const ulong NodeMask = 1023;
    private const ulong SequenceMask = 4095;

    private ulong time;
    private ulong sequence;

    public ulong Next(ulong clock)
    {
        if (clock > time)
        {
            time = clock;
            sequence = 0;
        }
        else if (sequence < SequenceMask)
        {
            sequence++;
        }
        else
        {
            time++;
            sequence = 0;
        }
        return time << TimeShift | node << NodeShift | sequence;
    }

    public static (int Node, int Sequence) Unpack(ulong id) => ((int)(id >> NodeShift & NodeMask), (int)(id & SequenceMask));
}

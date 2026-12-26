using System.Threading.Channels;
using FiveHead;

const int ScreenCount = 10_000;

Bench.Run(args, i => SingleThread.Run(() => Iterate(i)));

static async Task<uint> Iterate(int i)
{
    var seed = new Rng((uint)i).Next();
    using var permits = new SemaphoreSlim(64);
    var queue = Channel.CreateBounded<Report>(128);
    var collectors = Enumerable.Range(0, 16).Select(_ => Collect(queue.Reader)).ToArray();
    await Task.WhenAll(Enumerable.Range(0, ScreenCount).Select(screen => Probe(seed, screen, permits, queue.Writer)));
    queue.Writer.Complete();

    var values = new uint[ScreenCount];
    foreach (var outcomes in await Task.WhenAll(collectors))
    {
        foreach (var (screen, value) in outcomes) values[screen] = value;
    }
    var hash = new Hash();
    foreach (var value in values) hash.Add(value);
    return hash.Value;
}

static async Task Probe(uint seed, int screen, SemaphoreSlim permits, ChannelWriter<Report> queue)
{
    await permits.WaitAsync();
    var state = Mix(seed, (uint)screen);
    var steps = 3 + state % 4;
    for (var n = 0u; n < steps; n++) state = await Step(state, n);
    permits.Release();
    await queue.WriteAsync(new Report(screen, state));
}

static async Task<List<Outcome>> Collect(ChannelReader<Report> queue)
{
    var outcomes = new List<Outcome>();
    // Not ReadAllAsync, which waits with ConfigureAwait(false) and so would go on in the thread pool.
    while (await queue.WaitToReadAsync())
    {
        while (queue.TryRead(out var report))
        {
            var state = report.State;
            var parts = await Task.WhenAll(Enumerable.Range(0, 4).Select(part => ComputePart(state, (uint)part)));
            outcomes.Add(new Outcome(report.Screen, parts.Aggregate(state, Mix)));
        }
    }
    return outcomes;
}

static async Task<uint> ComputePart(uint state, uint part) => await Step(await Step(Mix(state, part), 0), 1);

static async Task<uint> Step(uint state, uint word)
{
    await Task.Yield();
    return Mix(state, word);
}

static uint Mix(uint a, uint b)
{
    var x = (a ^ b) * 0x9e3779b1;
    return x ^ x >> 15;
}

internal readonly record struct Report(int Screen, uint State);

internal readonly record struct Outcome(int Screen, uint Value);

/// <summary>Resumes every task on the thread that calls <see cref="Run"/>. Without it they would spread over the thread pool.</summary>
internal sealed class SingleThread : SynchronizationContext
{
    private readonly Queue<(SendOrPostCallback Resume, object? State)> ready = [];

    public override void Post(SendOrPostCallback d, object? state) => ready.Enqueue((d, state));

    public static T Run<T>(Func<Task<T>> main)
    {
        var context = new SingleThread();
        SetSynchronizationContext(context);
        var task = main();
        while (context.ready.TryDequeue(out var next)) next.Resume(next.State);
        return task.GetAwaiter().GetResult();
    }
}

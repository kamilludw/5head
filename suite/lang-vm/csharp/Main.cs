using FiveHead;

const int Generated = 20;

Bench.Run(args, i =>
{
    var rng = new Rng((uint)i);
    var hash = new Hash();
    CompileAndRun(hash, Programs.Primes, 1000 + rng.Below(25), 50);
    CompileAndRun(hash, Programs.Fib, 20 + rng.Below(3));
    for (var n = 0; n < Generated; n++) CompileAndRun(hash, Programs.Draw(rng), rng.Below(1_000_000));
    return hash.Value;
});

static void CompileAndRun(Hash hash, Function[] program, params int[] args)
{
    var code = Compiler.Compile(program);
    var (result, steps) = Machine.Execute(code, args);
    foreach (var word in code) hash.AddInt(word);
    hash.AddInt(code.Length);
    hash.AddInt(result);
    hash.AddInt(steps);
}

using FiveHead;

const int Chains = 1000;

var pool = Pool.Make(2000, 5);

Bench.Run(args, i =>
{
    var rng = new Rng((uint)i);
    var server = new Dictionary<string, string>();
    var requests = new Request[Chains];
    for (var chain = 0; chain < Chains; chain++) requests[chain] = AdServer.Publish(server, rng, pool, chain, i);
    var hash = new Hash();
    foreach (var request in requests) new Resolution(server, request).AddTo(hash);
    return hash.Value;
});

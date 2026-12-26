using System.Text.Json.Serialization;

namespace FiveHead.Servers.Bid;

internal sealed record BidRequest(string Id, long ScreenId, long FloorCents, long Category);

internal sealed record Answer(long PriceCents, string AdId);

/// <summary>What came of asking one DSP.</summary>
internal abstract record Outcome
{
    public sealed record Bid(int Dsp, string AdId, long PriceCents) : Outcome;

    public sealed record NoBid : Outcome;

    public sealed record Failure : Outcome;
}

internal sealed record Settlement(string Id, Outcome.Bid? Winner, int Bids, int NoBids, int Failures, int Skipped)
{
    /// <summary>The highest price wins and pays the second price or the floor. Outcomes are in the order of the DSPs, which settles ties.</summary>
    public static Settlement Of(BidRequest request, IReadOnlyCollection<Outcome> outcomes, int skipped)
    {
        var ranked = outcomes.OfType<Outcome.Bid>().OrderByDescending(bid => bid.PriceCents).ToList();
        var pays = ranked.Count > 1 ? ranked[1].PriceCents : request.FloorCents;
        return new Settlement(
            request.Id,
            ranked.Count > 0 ? ranked[0] with { PriceCents = pays } : null,
            ranked.Count,
            outcomes.Count(outcome => outcome is Outcome.NoBid),
            outcomes.Count(outcome => outcome is Outcome.Failure),
            skipped);
    }
}

[JsonSourceGenerationOptions(
    PropertyNamingPolicy = JsonKnownNamingPolicy.CamelCase,
    RespectNullableAnnotations = true,
    RespectRequiredConstructorParameters = true)]
[JsonSerializable(typeof(BidRequest))]
[JsonSerializable(typeof(Answer))]
[JsonSerializable(typeof(Settlement))]
internal sealed partial class BidJson : JsonSerializerContext;

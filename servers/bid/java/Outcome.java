/** What became of asking one DSP. */
sealed interface Outcome {
    record Bid(int dsp, String adId, long priceCents) implements Outcome {}

    record NoBid() implements Outcome {}

    record Failure() implements Outcome {}
}

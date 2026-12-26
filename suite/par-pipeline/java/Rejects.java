record Rejects(int unreadable, int forged, int unknown) {
    Rejects plus(Rejects more) {
        return new Rejects(unreadable + more.unreadable, forged + more.forged, unknown + more.unknown);
    }
}

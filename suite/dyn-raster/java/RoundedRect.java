record RoundedRect(int x, int y, int width, int height, int radius) {
    static RoundedRect circle(int centreX, int centreY, int radius) {
        return new RoundedRect(centreX - radius, centreY - radius, 2 * radius, 2 * radius, radius);
    }

    /** How many pixels the rounded corners take from either end of a row. */
    int cornerInset(int row) {
        // Twice the distance between the centres of the row and of the corner's circle.
        int distance = Math.max(2 * (radius - row) - 1, 2 * (row - height + radius) + 1);
        if (distance < 0) return 0;
        double chord = Math.sqrt(4 * radius * radius - distance * distance);
        return (int) Math.ceil(radius - chord / 2 - 0.5);
    }
}

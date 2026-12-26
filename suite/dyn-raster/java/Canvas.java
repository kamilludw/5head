import java.util.Arrays;

final class Canvas {
    final int width;
    final int height;
    /** RGBA, row by row. */
    private final byte[] pixels;

    Canvas(int width, int height) {
        this.width = width;
        this.height = height;
        pixels = new byte[width * height * 4];
    }

    void fillGradient(Colour from, Colour to, int dx, int dy) {
        int length = width * dx + height * dy;
        int stepX = (dx << 24) / length;
        int stepY = (dy << 24) / length;
        int offset = 0;
        for (int y = 0; y < height; y++) {
            for (int x = 0; x < width; x++) {
                int t = (x * stepX + y * stepY) >> 8;
                pixels[offset] = (byte) (from.r() + ((to.r() - from.r()) * t >> 16));
                pixels[offset + 1] = (byte) (from.g() + ((to.g() - from.g()) * t >> 16));
                pixels[offset + 2] = (byte) (from.b() + ((to.b() - from.b()) * t >> 16));
                pixels[offset + 3] = (byte) 255;
                offset += 4;
            }
        }
    }

    void fillRect(RoundedRect rect, Colour colour) {
        for (int row = 0; row < rect.height(); row++) {
            int inset = rect.cornerInset(row);
            fillSpan(rect.y() + row, rect.x() + inset, rect.x() + rect.width() - inset, colour);
        }
    }

    void drawText(int x, int y, int scale, String text, Colour colour) {
        for (int i = 0; i < text.length(); i++) {
            int left = x + 6 * scale * i;
            int[] glyph = Font.glyph(text.charAt(i));
            for (int row = 0; row < glyph.length; row++) {
                for (int column = 0; column < 5; column++) {
                    if ((glyph[row] >> (4 - column) & 1) == 0) continue;
                    int from = left + column * scale;
                    for (int line = 0; line < scale; line++) fillSpan(y + row * scale + line, from, from + scale, colour);
                }
            }
        }
    }

    void dropShadow(RoundedRect rect, int blur, Colour colour) {
        int margin = 2 * blur;
        byte[] mask = blurredMask(rect, blur, margin);
        int maskWidth = rect.width() + 2 * margin;
        int maskHeight = rect.height() + 2 * margin;
        int left = rect.x() - margin;
        int top = rect.y() - margin;
        for (int py = Math.max(top, 0); py < Math.min(top + maskHeight, height); py++) {
            for (int px = Math.max(left, 0); px < Math.min(left + maskWidth, width); px++) {
                int coverage = mask[(py - top) * maskWidth + px - left] & 0xff;
                blend((py * width + px) * 4, colour, over255(coverage * colour.a()));
            }
        }
    }

    /** The new size must be smaller than this one in both directions. */
    Canvas shrink(int newWidth, int newHeight) {
        var result = new Canvas(newWidth, newHeight);
        int stride = width * 4;
        int stepX = (width << 16) / newWidth;
        int stepY = (height << 16) / newHeight;
        int offset = 0;
        for (int y = 0; y < newHeight; y++) {
            int sourceY = y * stepY + ((stepY - 65_536) >> 1);
            int weightY = sourceY >> 8 & 255;
            int row = (sourceY >> 16) * stride;
            for (int x = 0; x < newWidth; x++) {
                int sourceX = x * stepX + ((stepX - 65_536) >> 1);
                int weightX = sourceX >> 8 & 255;
                int at = row + (sourceX >> 16) * 4;
                for (int channel = at; channel < at + 4; channel++) {
                    int above = (pixels[channel] & 0xff) * (256 - weightX) + (pixels[channel + 4] & 0xff) * weightX;
                    int below = (pixels[channel + stride] & 0xff) * (256 - weightX) + (pixels[channel + stride + 4] & 0xff) * weightX;
                    result.pixels[offset++] = (byte) ((above * (256 - weightY) + below * weightY + 32_768) >> 16);
                }
            }
        }
        return result;
    }

    /** The image as PNG stores it before compression: each row after a byte that says it is not filtered. */
    byte[] scanlines() {
        int stride = width * 4;
        var lines = new byte[(stride + 1) * height];
        for (int y = 0; y < height; y++) System.arraycopy(pixels, y * stride, lines, y * (stride + 1) + 1, stride);
        return lines;
    }

    private void fillSpan(int y, int from, int to, Colour colour) {
        if (y < 0 || y >= height) return;
        for (int x = Math.max(from, 0); x < Math.min(to, width); x++) blend((y * width + x) * 4, colour, colour.a());
    }

    private void blend(int offset, Colour colour, int alpha) {
        pixels[offset] = (byte) over255(colour.r() * alpha + (pixels[offset] & 0xff) * (255 - alpha));
        pixels[offset + 1] = (byte) over255(colour.g() * alpha + (pixels[offset + 1] & 0xff) * (255 - alpha));
        pixels[offset + 2] = (byte) over255(colour.b() * alpha + (pixels[offset + 2] & 0xff) * (255 - alpha));
    }

    /** {@code x / 255} rounded to the nearest integer, for the products of two bytes. */
    private static int over255(int x) {
        return (x + 128 + ((x + 128) >> 8)) >> 8;
    }

    private static byte[] blurredMask(RoundedRect rect, int blur, int margin) {
        int maskWidth = rect.width() + 2 * margin;
        var mask = new byte[maskWidth * (rect.height() + 2 * margin)];
        for (int row = 0; row < rect.height(); row++) {
            int inset = rect.cornerInset(row);
            int start = (row + margin) * maskWidth + margin;
            Arrays.fill(mask, start + inset, start + rect.width() - inset, (byte) 255);
        }
        var rowsDone = new byte[mask.length];
        for (int pass = 0; pass < 2; pass++) {
            blurRows(mask, rowsDone, maskWidth, blur);
            blurColumns(rowsDone, mask, maskWidth, blur);
        }
        return mask;
    }

    private static void blurRows(byte[] source, byte[] target, int width, int radius) {
        int reciprocal = 65_536 / (2 * radius + 1);
        for (int row = 0; row < source.length; row += width) {
            int sum = 0;
            for (int x = 0; x < radius; x++) sum += source[row + x] & 0xff;
            for (int x = 0; x < width; x++) {
                if (x + radius < width) sum += source[row + x + radius] & 0xff;
                if (x > radius) sum -= source[row + x - radius - 1] & 0xff;
                target[row + x] = (byte) ((sum * reciprocal + 32_768) >> 16);
            }
        }
    }

    /** Keeps one running sum per column, so that memory is read row by row. */
    private static void blurColumns(byte[] source, byte[] target, int width, int radius) {
        int reciprocal = 65_536 / (2 * radius + 1);
        int reach = radius * width;
        var sums = new int[width];
        for (int i = 0; i < reach; i++) sums[i % width] += source[i] & 0xff;
        for (int row = 0; row < source.length; row += width) {
            for (int x = 0; x < width; x++) {
                if (row + reach < source.length) sums[x] += source[row + reach + x] & 0xff;
                if (row > reach) sums[x] -= source[row - reach - width + x] & 0xff;
                target[row + x] = (byte) ((sums[x] * reciprocal + 32_768) >> 16);
            }
        }
    }
}

import java.util.ArrayList;
import java.util.List;

record Request(
        String id, long receivedUs, boolean test, Screen screen, List<Spot> spots, long[] blockedCategories, List<String> blockedDomains) {

    Request receivedAt(long us) {
        return new Request(id, us, test, screen, spots, blockedCategories, blockedDomains);
    }

    void write(Writer w) {
        w.text(1, id);
        w.integer(2, receivedUs);
        w.bool(3, test);
        int screenStart = w.open(4);
        screen.write(w);
        w.close(screenStart);
        for (var spot : spots) {
            int start = w.open(5);
            spot.write(w);
            w.close(start);
        }
        w.packed(6, blockedCategories);
        for (var domain : blockedDomains) w.textElement(7, domain);
    }

    static Request read(Reader r) throws DecodeException {
        var id = "";
        long receivedUs = 0;
        boolean test = false;
        var screen = Screen.EMPTY;
        var spots = new ArrayList<Spot>();
        var blockedCategories = new long[0];
        var blockedDomains = new ArrayList<String>();
        for (int tag = r.nextTag(); tag != 0; tag = r.nextTag()) {
            switch (tag) {
                case 1 << 3 | Wire.BYTES -> id = r.text();
                case 2 << 3 | Wire.VARINT -> receivedUs = r.varint();
                case 3 << 3 | Wire.VARINT -> test = r.bool();
                case 4 << 3 | Wire.BYTES -> screen = Screen.read(r.nested());
                case 5 << 3 | Wire.BYTES -> spots.add(Spot.read(r.nested()));
                case 6 << 3 | Wire.BYTES -> blockedCategories = r.packed(blockedCategories);
                case 7 << 3 | Wire.BYTES -> blockedDomains.add(r.text());
                default -> r.skip(tag);
            }
        }
        return new Request(id, receivedUs, test, screen, spots, blockedCategories, blockedDomains);
    }

    record Screen(String code, String place, long latMicro, long lonMicro, long width, long height, byte[] token) {
        static final Screen EMPTY = new Screen("", "", 0, 0, 0, 0, new byte[0]);

        void write(Writer w) {
            w.text(1, code);
            w.text(2, place);
            w.signed(3, latMicro);
            w.signed(4, lonMicro);
            w.integer(5, width);
            w.integer(6, height);
            w.blob(7, token);
        }

        static Screen read(Reader r) throws DecodeException {
            var code = "";
            var place = "";
            long latMicro = 0;
            long lonMicro = 0;
            long width = 0;
            long height = 0;
            var token = new byte[0];
            for (int tag = r.nextTag(); tag != 0; tag = r.nextTag()) {
                switch (tag) {
                    case 1 << 3 | Wire.BYTES -> code = r.text();
                    case 2 << 3 | Wire.BYTES -> place = r.text();
                    case 3 << 3 | Wire.VARINT -> latMicro = r.signed();
                    case 4 << 3 | Wire.VARINT -> lonMicro = r.signed();
                    case 5 << 3 | Wire.VARINT -> width = r.varint();
                    case 6 << 3 | Wire.VARINT -> height = r.varint();
                    case 7 << 3 | Wire.BYTES -> token = r.blob();
                    default -> r.skip(tag);
                }
            }
            return new Screen(code, place, latMicro, lonMicro, width, height, token);
        }
    }

    record Spot(long id, double floor, double impressions, long[] durationsMs, List<Deal> deals) {
        void write(Writer w) {
            w.integer(1, id);
            w.float64(2, floor);
            w.float64(3, impressions);
            w.packed(4, durationsMs);
            for (var deal : deals) {
                int start = w.open(5);
                deal.write(w);
                w.close(start);
            }
        }

        static Spot read(Reader r) throws DecodeException {
            long id = 0;
            double floor = 0;
            double impressions = 0;
            var durationsMs = new long[0];
            var deals = new ArrayList<Deal>();
            for (int tag = r.nextTag(); tag != 0; tag = r.nextTag()) {
                switch (tag) {
                    case 1 << 3 | Wire.VARINT -> id = r.varint();
                    case 2 << 3 | Wire.FIXED64 -> floor = r.float64();
                    case 3 << 3 | Wire.FIXED64 -> impressions = r.float64();
                    case 4 << 3 | Wire.BYTES -> durationsMs = r.packed(durationsMs);
                    case 5 << 3 | Wire.BYTES -> deals.add(Deal.read(r.nested()));
                    default -> r.skip(tag);
                }
            }
            return new Spot(id, floor, impressions, durationsMs, deals);
        }
    }

    record Deal(String id, double price, long balanceMicros) {
        void write(Writer w) {
            w.text(1, id);
            w.float64(2, price);
            w.signed(3, balanceMicros);
        }

        static Deal read(Reader r) throws DecodeException {
            var id = "";
            double price = 0;
            long balanceMicros = 0;
            for (int tag = r.nextTag(); tag != 0; tag = r.nextTag()) {
                switch (tag) {
                    case 1 << 3 | Wire.BYTES -> id = r.text();
                    case 2 << 3 | Wire.FIXED64 -> price = r.float64();
                    case 3 << 3 | Wire.VARINT -> balanceMicros = r.signed();
                    default -> r.skip(tag);
                }
            }
            return new Deal(id, price, balanceMicros);
        }
    }
}

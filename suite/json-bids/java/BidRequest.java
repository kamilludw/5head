import com.fasterxml.jackson.annotation.JsonProperty;
import java.util.List;
import java.util.Optional;
import java.util.OptionalLong;

/** The incoming dialect; fields the adapter has no use for are left out. */
record BidRequest(
        Optional<String> id, OptionalLong at, OptionalLong tmax, Optional<List<String>> cur, Optional<List<String>> bcat, Optional<List<String>> badv,
        OptionalLong test, Optional<Dooh> dooh, Optional<Device> device, Optional<List<Imp>> imp, Optional<Source> source) {
    record Dooh(Optional<String> id, Optional<String> name, Optional<List<String>> venuetype, Optional<Publisher> publisher) {}

    record Publisher(Optional<String> id) {}

    record Device(OptionalLong w, OptionalLong h, Optional<Geo> geo) {}

    record Geo(OptionalLong lat, OptionalLong lon, Optional<String> country, Optional<String> city) {}

    record Source(Optional<SupplyChain> schain) {}

    record SupplyChain(List<SupplyNode> nodes) {}

    record SupplyNode(String asi, String sid) {}

    record Imp(
            String id, OptionalLong bidfloor, Optional<String> bidfloorcur, OptionalLong dt, Optional<Quantity> qty, Optional<Video> video,
            Optional<Banner> banner, Optional<Pmp> pmp) {}

    record Quantity(long multiplier) {}

    record Video(List<String> mimes, OptionalLong minduration, OptionalLong maxduration, OptionalLong w, OptionalLong h) {}

    record Banner(List<String> mimes, OptionalLong w, OptionalLong h) {}

    record Pmp(@JsonProperty("private_auction") OptionalLong privateAuction, Optional<List<Deal>> deals) {}

    record Deal(String id, OptionalLong bidfloor, OptionalLong at, Optional<List<String>> wseat) {}
}

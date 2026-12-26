import com.fasterxml.jackson.annotation.JsonFormat;
import com.fasterxml.jackson.annotation.JsonInclude;
import com.fasterxml.jackson.annotation.JsonProperty;
import java.util.List;
import java.util.Optional;
import java.util.OptionalInt;

record Catalogue(String owner, int generatedAt, List<Network> networks) {
    record Network(int id, String name, Contact contact, List<Site> sites) {}

    record Contact(String email, Optional<String> phone) {}

    record Site(String ref, Address address, String venue, Position position, Optional<String> notes, List<Panel> panels) {}

    record Address(String street, Optional<String> zip, String city, String country) {}

    /** In millionths of a degree. */
    @JsonFormat(shape = JsonFormat.Shape.ARRAY)
    record Position(int lat, int lon) {}

    /** @param hours Monday first */
    record Panel(
            String code, Optional<String> label, Size size, boolean audio, Optional<String> installed, List<Hours> hours, List<Rate> rates,
            int weekly, List<Integer> blocked, List<String> tags, @JsonInclude(JsonInclude.Include.NON_ABSENT) Optional<List<Photo>> photos) {}

    @JsonFormat(shape = JsonFormat.Shape.ARRAY)
    record Size(int width, int height) {}

    @JsonFormat(shape = JsonFormat.Shape.ARRAY)
    record Hours(int opens, int closes) {}

    record Rate(Daypart daypart, int cpm, OptionalInt minSpend) {}

    record Photo(String url, int width, int height) {}

    enum Daypart {
        @JsonProperty("morning") MORNING,
        @JsonProperty("day") DAY,
        @JsonProperty("evening") EVENING,
        @JsonProperty("night") NIGHT
    }
}

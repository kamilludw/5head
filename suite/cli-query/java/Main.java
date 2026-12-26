import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import tools.jackson.core.util.DefaultIndenter;
import tools.jackson.core.util.DefaultPrettyPrinter;
import tools.jackson.core.util.Separators;
import tools.jackson.databind.DeserializationFeature;
import tools.jackson.databind.MapperFeature;
import tools.jackson.databind.json.JsonMapper;

/** One value to a line, two spaces deep, as other libraries write JSON. */
static DefaultPrettyPrinter indented() {
    var separators = Separators.createDefaultInstance().withObjectNameValueSpacing(Separators.Spacing.AFTER).withArrayEmptySeparator("");
    return new DefaultPrettyPrinter(separators).withArrayIndenter(DefaultIndenter.SYSTEM_LINEFEED_INSTANCE);
}

void main(String[] args) throws IOException {
    if (args.length == 0) {
        System.err.println("usage: cli-query <file>");
        System.exit(1);
    }
    var json = JsonMapper.builder()
            .disable(MapperFeature.ALLOW_COERCION_OF_SCALARS)
            .enable(DeserializationFeature.FAIL_ON_MISSING_CREATOR_PROPERTIES)
            .build();
    var export = json.readValue(Files.readAllBytes(Path.of(args[0])), Export.class);
    var answer = json.writer().with(indented()).writeValueAsString(Query.report(export));
    System.out.writeBytes((answer + "\n").getBytes(StandardCharsets.UTF_8));
    System.out.flush();
}

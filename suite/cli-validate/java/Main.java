import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.json.JsonMapper;

void main(String[] args) throws IOException {
    if (args.length == 0) {
        System.err.println("usage: cli-validate <file>");
        System.exit(1);
    }
    var config = JsonMapper.shared().readValue(Files.readAllBytes(Path.of(args[0])), JsonNode.class);
    System.out.writeBytes(Validator.validate(config).getBytes(StandardCharsets.UTF_8));
    System.out.flush();
}

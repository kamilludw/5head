import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;

void main(String[] args) throws IOException {
    if (args.length == 0) {
        System.err.println("usage: cli-log <file>");
        System.exit(1);
    }
    var summary = new Summary();
    Files.readString(Path.of(args[0])).lines().forEach(summary::add);
    System.out.writeBytes(summary.report().getBytes(StandardCharsets.UTF_8));
    System.out.flush();
}

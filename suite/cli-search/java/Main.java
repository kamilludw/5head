import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.FileVisitResult;
import java.nio.file.Files;
import java.nio.file.NotDirectoryException;
import java.nio.file.Path;
import java.nio.file.SimpleFileVisitor;
import java.nio.file.attribute.BasicFileAttributes;
import java.util.ArrayList;
import java.util.Collections;
import java.util.List;

/** Paths below {@code root}, sorted. */
static List<String> listFiles(Path root) throws IOException {
    if (!Files.isDirectory(root)) throw new NotDirectoryException(root.toString());
    var files = new ArrayList<String>();
    Files.walkFileTree(root, new SimpleFileVisitor<>() {
        @Override
        public FileVisitResult preVisitDirectory(Path directory, BasicFileAttributes attributes) {
            return isHidden(directory) && !directory.equals(root) ? FileVisitResult.SKIP_SUBTREE : FileVisitResult.CONTINUE;
        }

        @Override
        public FileVisitResult visitFile(Path file, BasicFileAttributes attributes) {
            if (attributes.isRegularFile() && !isHidden(file)) files.add(root.relativize(file).toString());
            return FileVisitResult.CONTINUE;
        }
    });
    Collections.sort(files);
    return files;
}

static boolean isHidden(Path path) {
    return path.getFileName().toString().startsWith(".");
}

void main(String[] args) throws IOException {
    if (args.length == 0) {
        System.err.println("usage: cli-search <directory>");
        System.exit(1);
    }
    var root = Path.of(args[0]);
    var search = new Search();
    for (var path : listFiles(root)) search.addFile(path, Files.readAllBytes(root.resolve(path)));
    System.out.writeBytes(search.report().getBytes(StandardCharsets.UTF_8));
    System.out.flush();
}

import java.util.List;

record Batch<T>(List<T> plays, Rejects rejects) {}

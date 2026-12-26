import java.util.concurrent.ConcurrentHashMap;
import web.HttpError;
import web.Web;

record Entry(String key, String value, int version) {}

record Write(String value) {}

record Written(String key, int version) {}

void main() throws Exception {
    var entries = new ConcurrentHashMap<String, Entry>();

    var router = Web.router();
    router.on("GET", "/kv/{key}", call -> {
        var entry = entries.get(call.parameter("key"));
        if (entry == null) throw HttpError.notFound();
        return entry;
    });
    router.on("PUT", "/kv/{key}", call -> {
        var value = call.body(Write.class).value();
        var entry = entries.compute(call.parameter("key"), (key, old) -> new Entry(key, value, old == null ? 1 : old.version() + 1));
        return new Written(entry.key(), entry.version());
    });

    var server = Web.server();
    server.setHandler(router);
    server.start();
}

import com.zaxxer.hikari.HikariConfig;
import com.zaxxer.hikari.HikariDataSource;
import java.net.URI;
import java.sql.Connection;
import java.sql.PreparedStatement;
import java.sql.ResultSet;
import java.sql.SQLException;
import java.util.ArrayList;
import java.util.List;
import java.util.Optional;

/** The connection pool. */
final class Database {
    @FunctionalInterface
    interface Work<T> {
        T run(Session session) throws SQLException, ApiException;
    }

    @FunctionalInterface
    interface RowMapper<T> {
        T map(ResultSet row) throws SQLException;
    }

    private final HikariDataSource pool;

    /** The URL has the form {@code postgres://user:password@host:port/database}. */
    Database(String url, int size) {
        var uri = URI.create(url);
        // URI has no host if that starts with a digit.
        var authority = uri.getAuthority();
        int at = authority.lastIndexOf('@');
        var user = authority.substring(0, at).split(":", 2);
        var config = new HikariConfig();
        config.setJdbcUrl("jdbc:postgresql://" + authority.substring(at + 1) + uri.getPath());
        config.setUsername(user[0]);
        config.setPassword(user[1]);
        config.setMaximumPoolSize(size);
        // Otherwise the driver sends a SET of its own on every new connection.
        config.addDataSourceProperty("assumeMinServerVersion", "12");
        pool = new HikariDataSource(config);
    }

    <T> T run(Work<T> work) throws SQLException, ApiException {
        try (var connection = pool.getConnection()) {
            return work.run(new Session(connection));
        }
    }

    <T> T transaction(Work<T> work) throws SQLException, ApiException {
        // The pool rolls back whatever hasn't been committed when the connection is closed.
        try (var connection = pool.getConnection()) {
            connection.setAutoCommit(false);
            T result = work.run(new Session(connection));
            connection.commit();
            return result;
        }
    }

    /**
     * A connection while one piece of work has it. JDBC writes parameters as {@code ?} and numbers them from left to
     * right. A parameter that appears again is written {@code $2}, which the driver passes on.
     */
    record Session(Connection connection) {
        <T> List<T> list(String sql, RowMapper<T> mapper, Object... parameters) throws SQLException {
            try (var statement = prepare(sql, parameters); var rows = statement.executeQuery()) {
                var result = new ArrayList<T>();
                while (rows.next()) result.add(mapper.map(rows));
                return result;
            }
        }

        <T> Optional<T> find(String sql, RowMapper<T> mapper, Object... parameters) throws SQLException {
            return list(sql, mapper, parameters).stream().findFirst();
        }

        void execute(String sql, Object... parameters) throws SQLException {
            try (var statement = prepare(sql, parameters)) {
                statement.execute();
            }
        }

        private PreparedStatement prepare(String sql, Object... parameters) throws SQLException {
            var statement = connection.prepareStatement(sql);
            for (int i = 0; i < parameters.length; i++) statement.setObject(i + 1, parameters[i]);
            return statement;
        }
    }
}

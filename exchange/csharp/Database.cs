using Npgsql;

namespace FiveHead.Exchange;

internal static class Database
{
    public static NpgsqlDataSource Open(string url, int poolSize)
    {
        var uri = new Uri(url);
        var credentials = uri.UserInfo.Split(':', 2);
        var settings = new NpgsqlConnectionStringBuilder
        {
            Host = uri.Host,
            Port = uri.Port,
            Username = Uri.UnescapeDataString(credentials[0]),
            Password = Uri.UnescapeDataString(credentials[1]),
            Database = uri.AbsolutePath.TrimStart('/'),
            MaxPoolSize = poolSize,
            // Npgsql prepares statements only if told how many. There are fewer than this.
            MaxAutoPrepare = 50,
            // No request changes the session, so there is nothing to discard when a connection returns to the pool.
            NoResetOnClose = true,
        };
        var builder = new NpgsqlDataSourceBuilder(settings.ConnectionString);
        // Npgsql knows the built-in types, and there are no others to ask the server about.
        builder.ConfigureTypeLoading(types => types.EnableTypeLoading(false));
        return builder.Build();
    }

    public static NpgsqlCommand Sql(this NpgsqlDataSource db, string text, params ReadOnlySpan<object?> values) =>
        db.CreateCommand(text).With(values);

    public static NpgsqlCommand Sql(this NpgsqlTransaction transaction, string text, params ReadOnlySpan<object?> values) =>
        new NpgsqlCommand(text, transaction.Connection, transaction).With(values);

    /// <summary>Returns the number of rows.</summary>
    public static async Task<int> ForEachAsync(this NpgsqlCommand command, Action<NpgsqlDataReader> visit, CancellationToken cancellationToken)
    {
        await using var _ = command;
        await using var reader = await command.ExecuteReaderAsync(cancellationToken);
        var count = 0;
        for (; await reader.ReadAsync(cancellationToken); count++) visit(reader);
        return count;
    }

    public static async Task<List<T>> ListAsync<T>(this NpgsqlCommand command, Func<NpgsqlDataReader, T> read, CancellationToken cancellationToken)
    {
        var rows = new List<T>();
        await command.ForEachAsync(row => rows.Add(read(row)), cancellationToken);
        return rows;
    }

    /// <summary>For statements that always return one row.</summary>
    public static async Task<T> SingleAsync<T>(this NpgsqlCommand command, Func<NpgsqlDataReader, T> read, CancellationToken cancellationToken) =>
        (await command.ListAsync(read, cancellationToken)).Single();

    /// <summary>For statements that return one row or none.</summary>
    public static async Task<T> SingleAsync<T>(
        this NpgsqlCommand command, Func<NpgsqlDataReader, T> read, Func<Exception> whenMissing, CancellationToken cancellationToken)
    {
        await using var _ = command;
        await using var reader = await command.ExecuteReaderAsync(cancellationToken);
        return await reader.ReadAsync(cancellationToken) ? read(reader) : throw whenMissing();
    }

    public static async Task ExecuteAsync(this NpgsqlCommand command, CancellationToken cancellationToken)
    {
        await using var _ = command;
        await command.ExecuteNonQueryAsync(cancellationToken);
    }

    private static NpgsqlCommand With(this NpgsqlCommand command, ReadOnlySpan<object?> values)
    {
        foreach (var value in values) command.Parameters.Add(new NpgsqlParameter { Value = value ?? DBNull.Value });
        return command;
    }
}

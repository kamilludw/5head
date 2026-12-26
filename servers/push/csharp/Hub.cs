using System.Net.WebSockets;
using System.Runtime.CompilerServices;
using System.Threading.Channels;

namespace FiveHead.Servers.Push;

/// <summary>Everyone who hears the broadcasts.</summary>
internal sealed class Hub
{
    private readonly Lock gate = new();
    private readonly HashSet<Client> clients = [];

    public void Broadcast(byte[] message)
    {
        lock (gate)
        {
            foreach (var client in clients) client.Send(message);
        }
    }

    /// <summary>Echoes and broadcasts until the client leaves.</summary>
    public async Task ServeAsync(WebSocket socket, HttpContext context)
    {
        var client = Join(context);
        try
        {
            await Task.WhenAll(ReceiveAsync(socket, client, context.RequestAborted), SendAsync(socket, client, context.RequestAborted));
        }
        catch (Exception error) when (error is WebSocketException or OperationCanceledException)
        {
            // The client has gone without saying goodbye.
        }
    }

    public async IAsyncEnumerable<byte[]> EventsAsync(HttpContext context, [EnumeratorCancellation] CancellationToken cancellationToken)
    {
        var client = Join(context);
        try
        {
            // Otherwise the headers would wait for the first message.
            await context.Response.Body.FlushAsync(cancellationToken);
            await foreach (var message in client.Messages.ReadAllAsync(cancellationToken)) yield return message;
        }
        finally
        {
            Leave(client);
        }
    }

    private async Task ReceiveAsync(WebSocket socket, Client client, CancellationToken cancellationToken)
    {
        var buffer = new byte[4096];
        using var message = new MemoryStream();
        try
        {
            while (true)
            {
                var part = await socket.ReceiveAsync(buffer.AsMemory(), cancellationToken);
                if (part.MessageType == WebSocketMessageType.Close) return;
                message.Write(buffer, 0, part.Count);
                if (!part.EndOfMessage) continue;
                client.Send(message.ToArray());
                message.SetLength(0);
            }
        }
        finally
        {
            Leave(client);
        }
    }

    private static async Task SendAsync(WebSocket socket, Client client, CancellationToken cancellationToken)
    {
        await foreach (var message in client.Messages.ReadAllAsync(cancellationToken))
        {
            await socket.SendAsync(message, WebSocketMessageType.Text, endOfMessage: true, cancellationToken);
        }
        await socket.CloseOutputAsync(WebSocketCloseStatus.NormalClosure, statusDescription: null, cancellationToken);
    }

    private Client Join(HttpContext context)
    {
        var client = new Client(context);
        lock (gate) clients.Add(client);
        return client;
    }

    private void Leave(Client client)
    {
        lock (gate) clients.Remove(client);
        client.Complete();
    }
}

/// <summary>The messages on their way to one connection.</summary>
internal sealed class Client(HttpContext context)
{
    /// <summary>How many messages a slow client may fall behind before it is dropped.</summary>
    private const int QueueLength = 16;

    private readonly Channel<byte[]> queue = Channel.CreateBounded<byte[]>(new BoundedChannelOptions(QueueLength) { SingleReader = true });

    public ChannelReader<byte[]> Messages => queue.Reader;

    public void Send(byte[] message)
    {
        if (!queue.Writer.TryWrite(message)) context.Abort();
    }

    public void Complete() => queue.Writer.Complete();
}

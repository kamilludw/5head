using FiveHead.Servers;
using FiveHead.Servers.Push;

var hub = new Hub();

var app = Service.Create(args);
app.UseWebSockets();
app.MapGet("/ws", async (HttpContext context) =>
{
    if (!context.WebSockets.IsWebSocketRequest) return Results.BadRequest();
    using var socket = await context.WebSockets.AcceptWebSocketAsync();
    await hub.ServeAsync(socket, context);
    return Results.Empty;
});
app.MapGet("/events", (HttpContext context) => TypedResults.ServerSentEvents(hub.EventsAsync(context, context.RequestAborted)));
app.MapPost("/broadcast", async (Stream body, CancellationToken cancellationToken) =>
{
    using var message = new MemoryStream();
    await body.CopyToAsync(message, cancellationToken);
    hub.Broadcast(message.ToArray());
    return Success.Instance;
});
app.Listen();

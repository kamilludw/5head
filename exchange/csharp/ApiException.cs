using Microsoft.AspNetCore.Diagnostics;

namespace FiveHead.Exchange;

/// <summary>Ends a request, and any transaction it has open, with an error the client can act on.</summary>
internal sealed class ApiException(int status, string code) : Exception(code)
{
    public int Status => status;

    public static ApiException BadRequest() => new(400, "bad_request");
    public static ApiException Unauthorized() => new(401, "unauthorized");
    public static ApiException Forbidden() => new(403, "forbidden");
    public static ApiException NotFound() => new(404, "not_found");
    public static ApiException NameTaken() => new(409, "name_taken");
    public static ApiException MarketClosed() => new(409, "market_closed");
    public static ApiException OrderNotOpen() => new(409, "order_not_open");
    public static ApiException InsufficientFunds() => new(422, "insufficient_funds");
    private static ApiException Internal() => new(500, "internal");

    /// <summary>Answers with these errors. Any other exception is logged and becomes a 500.</summary>
    public static readonly ExceptionHandlerOptions Handler = new()
    {
        ExceptionHandler = context =>
        {
            var error = context.Features.Get<IExceptionHandlerFeature>()?.Error as ApiException ?? Internal();
            context.Response.StatusCode = error.Status;
            return context.Response.WriteAsJsonAsync(new ErrorBody(error.Message), ExchangeJson.Default.ErrorBody);
        },
        AllowStatusCode404Response = true,
        SuppressDiagnosticsCallback = context => context.Exception is ApiException,
    };
}

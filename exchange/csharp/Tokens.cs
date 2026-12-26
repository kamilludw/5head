using System.Globalization;
using System.Security.Cryptography;
using System.Text;

namespace FiveHead.Exchange;

internal sealed class Tokens(string secret)
{
    public const int AdminId = 0;

    private const string Scheme = "Bearer ";

    private readonly byte[] key = Encoding.UTF8.GetBytes(secret);

    public string Sign(int userId)
    {
        var id = userId.ToString(CultureInfo.InvariantCulture);
        return $"{id}.{Convert.ToHexStringLower(HMACSHA256.HashData(key, Encoding.UTF8.GetBytes(id)))}";
    }

    /// <summary>The user who sent the request.</summary>
    public int Authenticate(HttpRequest request)
    {
        var header = request.Headers.Authorization.ToString();
        if (!header.StartsWith(Scheme, StringComparison.Ordinal)) throw ApiException.Unauthorized();
        var token = header[Scheme.Length..];
        var id = token.Split('.')[0];
        var userId = id == "0" ? AdminId : Input.ParseId(id) ?? throw ApiException.Unauthorized();
        var isGenuine = CryptographicOperations.FixedTimeEquals(Encoding.UTF8.GetBytes(token), Encoding.UTF8.GetBytes(Sign(userId)));
        return isGenuine ? userId : throw ApiException.Unauthorized();
    }
}

import java.nio.charset.StandardCharsets;
import java.security.GeneralSecurityException;
import java.security.MessageDigest;
import java.util.HexFormat;
import java.util.regex.Pattern;
import javax.crypto.Mac;
import javax.crypto.spec.SecretKeySpec;

/** A token is the user id and its signature. */
final class Tokens {
    private static final String ALGORITHM = "HmacSHA256";
    private static final Pattern HEADER = Pattern.compile("Bearer ((0|[1-9][0-9]{0,8})\\.[0-9a-f]{64})");

    private final SecretKeySpec key;

    Tokens(String secret) {
        key = new SecretKeySpec(secret.getBytes(StandardCharsets.UTF_8), ALGORITHM);
    }

    String sign(int userId) {
        var id = Integer.toString(userId);
        try {
            var mac = Mac.getInstance(ALGORITHM);
            mac.init(key);
            return id + "." + HexFormat.of().formatHex(mac.doFinal(id.getBytes(StandardCharsets.UTF_8)));
        } catch (GeneralSecurityException e) {
            throw new IllegalStateException(e);
        }
    }

    int requireUser(Call call) throws ApiException {
        var header = call.authorization();
        var matcher = HEADER.matcher(header == null ? "" : header);
        if (matcher.matches()) {
            int userId = Integer.parseInt(matcher.group(2));
            if (MessageDigest.isEqual(matcher.group(1).getBytes(StandardCharsets.UTF_8), sign(userId).getBytes(StandardCharsets.UTF_8))) return userId;
        }
        throw new ApiException(ApiException.Reason.UNAUTHORIZED);
    }
}

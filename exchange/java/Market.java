import java.sql.ResultSet;
import java.sql.SQLException;

record Market(int id, String slug, String question, String category, String status, String outcome, Integer lastPrice, long volume) {
    static final String COLUMNS = "id, slug, question, category, status, outcome, last_price, volume";

    static Market of(ResultSet row) throws SQLException {
        return new Market(
                row.getInt(1), row.getString(2), row.getString(3), row.getString(4), row.getString(5), row.getString(6),
                row.getObject(7, Integer.class), row.getLong(8));
    }

    static Market find(Database.Session db, int id) throws SQLException, ApiException {
        return db.find("SELECT " + COLUMNS + " FROM markets WHERE id = ?", Market::of, id)
                .orElseThrow(() -> new ApiException(ApiException.Reason.NOT_FOUND));
    }

    /** Whoever changes a market or its orders takes this lock first. */
    static void lockOpen(Database.Session db, int id) throws SQLException, ApiException {
        var status = db.find("SELECT status FROM markets WHERE id = ? FOR NO KEY UPDATE", row -> row.getString(1), id)
                .orElseThrow(() -> new ApiException(ApiException.Reason.NOT_FOUND));
        if (!status.equals("open")) throw new ApiException(ApiException.Reason.MARKET_CLOSED);
    }
}

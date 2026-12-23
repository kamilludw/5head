use hmac::{Hmac, KeyInit, Mac};
use sha2::Sha256;

fn mac(secret: &[u8], user_id: &str) -> Hmac<Sha256> {
    let mut mac = Hmac::<Sha256>::new_from_slice(secret).expect("HMAC takes a key of any length");
    mac.update(user_id.as_bytes());
    mac
}

pub fn sign_token(secret: &[u8], user_id: i32) -> String {
    let id = user_id.to_string();
    let signature = hex::encode(mac(secret, &id).finalize().into_bytes());
    format!("{id}.{signature}")
}

/// The user id in a valid `Authorization` header.
pub fn verify_token(secret: &[u8], header: &str) -> Option<i32> {
    let (id, signature) = header.strip_prefix("Bearer ")?.split_once('.')?;
    let user_id = if id == "0" { 0 } else { parse_id(id)? };
    // `hex` also decodes uppercase, which the spec does not allow.
    if signature.bytes().any(|b| b.is_ascii_uppercase()) {
        return None;
    }
    mac(secret, id).verify_slice(&hex::decode(signature).ok()?).ok()?;
    Some(user_id)
}

/// Accepts `[1-9][0-9]{0,8}`.
pub fn parse_id(s: &str) -> Option<i32> {
    if s.starts_with('0') { None } else { parse_digits(s) }
}

/// Accepts `[0-9]{1,9}`.
pub fn parse_digits(s: &str) -> Option<i32> {
    let valid = (1..=9).contains(&s.len()) && s.bytes().all(|b| b.is_ascii_digit());
    if valid { s.parse().ok() } else { None }
}

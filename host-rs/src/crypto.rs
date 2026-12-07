use chacha20poly1305::{
    aead::{Aead, KeyInit, Payload},
    ChaCha20Poly1305, Nonce,
};
use hkdf::Hkdf;
use hmac::{Hmac, Mac};
use sha2::Sha256;
use x25519_dalek::{PublicKey, StaticSecret};

type HmacSha256 = Hmac<Sha256>;

pub fn generate_keypair() -> (StaticSecret, [u8; 32]) {
    let secret = StaticSecret::random_from_rng(rand::thread_rng());
    let pubkey = PublicKey::from(&secret).to_bytes();
    (secret, pubkey)
}

pub fn derive_session_key(secret: &StaticSecret, peer_pub: &[u8; 32], salt: &[u8], pin: &str) -> [u8; 32] {
    let peer = PublicKey::from(*peer_pub);
    let shared = secret.diffie_hellman(&peer);
    let hk = Hkdf::<Sha256>::new(Some(salt), shared.as_bytes());
    let info = format!("pokepad-v1-session:{pin}");
    let mut okm = [0u8; 32];
    hk.expand(info.as_bytes(), &mut okm).expect("HKDF expand failed");
    okm
}

pub fn pairing_proof(key: &[u8; 32], label: &str, client_pub: &[u8], host_pub: &[u8]) -> [u8; 32] {
    let mut mac = <HmacSha256 as Mac>::new_from_slice(key).expect("HMAC key");
    mac.update(label.as_bytes());
    mac.update(client_pub);
    mac.update(host_pub);
    mac.finalize().into_bytes().into()
}

pub fn build_nonce(channel: u8, direction: u8, sequence: u64) -> [u8; 12] {
    let mut nonce = [0u8; 12];
    nonce[0] = channel;
    nonce[1] = direction;
    nonce[4..12].copy_from_slice(&sequence.to_be_bytes());
    nonce
}

pub fn encrypt(key: &[u8; 32], nonce_bytes: &[u8; 12], plaintext: &[u8], aad: &[u8]) -> Result<Vec<u8>, ()> {
    let cipher = ChaCha20Poly1305::new(key.into());
    let nonce = Nonce::from_slice(nonce_bytes);
    cipher.encrypt(nonce, Payload { msg: plaintext, aad }).map_err(|_| ())
}

pub fn decrypt(key: &[u8; 32], nonce_bytes: &[u8; 12], ciphertext: &[u8], aad: &[u8]) -> Result<Vec<u8>, ()> {
    let cipher = ChaCha20Poly1305::new(key.into());
    let nonce = Nonce::from_slice(nonce_bytes);
    cipher.decrypt(nonce, Payload { msg: ciphertext, aad }).map_err(|_| ())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn x25519_and_chacha_roundtrip() {
        let (s_phone, p_phone) = generate_keypair();
        let (s_mac, p_mac) = generate_keypair();
        let salt = [7u8; 16];
        let k1 = derive_session_key(&s_phone, &p_mac, &salt, "123456");
        let k2 = derive_session_key(&s_mac, &p_phone, &salt, "123456");
        assert_eq!(k1, k2);

        let nonce = build_nonce(2, 1, 9);
        let aad = b"hdr";
        let ct = encrypt(&k1, &nonce, b"pokepad", aad).unwrap();
        let pt = decrypt(&k2, &nonce, &ct, aad).unwrap();
        assert_eq!(pt, b"pokepad");
    }
}

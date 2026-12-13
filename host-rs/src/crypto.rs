use chacha20poly1305::{
    aead::{Aead, Payload},
    ChaCha20Poly1305, Nonce,
};
use getrandom::SysRng;
use getrandom::rand_core::UnwrapErr;
use hkdf::Hkdf;
use hmac::{Hmac, KeyInit as HmacKeyInit, Mac};
use p256::Scalar;
use pakery_core::crypto::CpaceGroup;
use pakery_crypto::{P256Group, Spake2P256};
use pakery_spake2::{PartyB, Spake2Output};
use sha2::Sha256;
use subtle::ConstantTimeEq;
use zeroize::Zeroizing;

type HmacSha256 = Hmac<Sha256>;

pub const DIR_CLIENT_TO_HOST: u8 = 0x01;
pub const DIR_HOST_TO_CLIENT: u8 = 0x02;

pub const SPAKE2_ID_CLIENT: &[u8] = b"gamepad-client-v2";
pub const SPAKE2_ID_HOST: &[u8] = b"gamepad-host-v2";
pub const SPAKE2_AAD: &[u8] = b"gamepad-v2";

pub fn ct_eq(a: &[u8], b: &[u8]) -> bool {
    a.len() == b.len() && bool::from(a.ct_eq(b))
}

pub fn derive_spake2_w(secret: &[u8], auth_mode: u8) -> Result<Scalar, &'static str> {
    let hk = Hkdf::<Sha256>::new(Some(b"gamepad-v2-spake2-w"), secret);
    let mut wide = Zeroizing::new([0u8; 64]);
    hk.expand(&[auth_mode], &mut *wide)
        .map_err(|_| "HKDF expand failed")?;
    P256Group::scalar_from_wide_bytes(&*wide).map_err(|_| "scalar reduce failed")
}

pub fn spake2_host_respond(
    w: &Scalar,
    pa_bytes: &[u8],
) -> Result<(Vec<u8>, Spake2Output), &'static str> {
    let mut rng = UnwrapErr(SysRng);
    let (pb_bytes, state_b) = PartyB::<Spake2P256>::start(
        w,
        SPAKE2_ID_CLIENT,
        SPAKE2_ID_HOST,
        SPAKE2_AAD,
        &mut rng,
    )
    .map_err(|_| "SPAKE2 host start failed")?;
    let output_b = state_b
        .finish(pa_bytes)
        .map_err(|_| "SPAKE2 invalid peer share")?;
    Ok((pb_bytes, output_b))
}

pub fn derive_root_psk(
    ke: &[u8],
    client_nonce: &[u8; 16],
    host_nonce: &[u8; 16],
    device_id: &[u8; 16],
) -> Zeroizing<[u8; 32]> {
    let hk = Hkdf::<Sha256>::new(Some(b"gamepad-v2-root"), ke);
    let mut info = [0u8; 48];
    info[..16].copy_from_slice(client_nonce);
    info[16..32].copy_from_slice(host_nonce);
    info[32..48].copy_from_slice(device_id);
    let mut out = Zeroizing::new([0u8; 32]);
    hk.expand(&info, &mut *out).expect("HKDF expand failed");
    out
}

pub fn derive_directional_keys(
    root_psk: &[u8; 32],
    client_nonce: &[u8; 16],
    host_nonce: &[u8; 16],
) -> (Zeroizing<[u8; 32]>, Zeroizing<[u8; 32]>) {
    let mut salt = [0u8; 32];
    salt[..16].copy_from_slice(client_nonce);
    salt[16..32].copy_from_slice(host_nonce);
    let hk = Hkdf::<Sha256>::new(Some(&salt), root_psk);
    let mut k_c2h = Zeroizing::new([0u8; 32]);
    let mut k_h2c = Zeroizing::new([0u8; 32]);
    hk.expand(b"gamepad-v2-c2h", &mut *k_c2h)
        .expect("HKDF expand failed");
    hk.expand(b"gamepad-v2-h2c", &mut *k_h2c)
        .expect("HKDF expand failed");
    (k_c2h, k_h2c)
}

pub fn hmac_sha256_3(key: &[u8; 32], label: &[u8], a: &[u8], b: &[u8], c: &[u8]) -> [u8; 32] {
    let mut mac = <HmacSha256 as HmacKeyInit>::new_from_slice(key).expect("HMAC key");
    mac.update(label);
    mac.update(a);
    mac.update(b);
    mac.update(c);
    mac.finalize().into_bytes().into()
}

pub fn build_nonce(direction: u8, sequence: u64) -> [u8; 12] {
    let mut nonce = [0u8; 12];
    nonce[0] = direction;
    nonce[4..12].copy_from_slice(&sequence.to_be_bytes());
    nonce
}

pub fn encrypt(key: &[u8; 32], nonce_bytes: &[u8; 12], plaintext: &[u8], aad: &[u8]) -> Result<Vec<u8>, ()> {
    let cipher = <ChaCha20Poly1305 as chacha20poly1305::KeyInit>::new(key.into());
    let nonce = Nonce::from_slice(nonce_bytes);
    cipher.encrypt(nonce, Payload { msg: plaintext, aad }).map_err(|_| ())
}

pub fn decrypt(key: &[u8; 32], nonce_bytes: &[u8; 12], ciphertext: &[u8], aad: &[u8]) -> Result<Vec<u8>, ()> {
    let cipher = <ChaCha20Poly1305 as chacha20poly1305::KeyInit>::new(key.into());
    let nonce = Nonce::from_slice(nonce_bytes);
    cipher.decrypt(nonce, Payload { msg: ciphertext, aad }).map_err(|_| ())
}

#[cfg(test)]
mod tests {
    use super::*;
    use pakery_spake2::PartyA;
    use std::collections::HashSet;

    #[test]
    fn spake2_p256_pairing_and_directional_keys_roundtrip() {
        let w = derive_spake2_w(b"482913", 0x00).unwrap();
        let mut rng = UnwrapErr(SysRng);
        let (pa, state_a) =
            PartyA::<Spake2P256>::start(&w, SPAKE2_ID_CLIENT, SPAKE2_ID_HOST, SPAKE2_AAD, &mut rng)
                .unwrap();
        let (pb, out_b) = spake2_host_respond(&w, &pa).unwrap();
        let out_a = state_a.finish(&pb).unwrap();

        assert!(out_b.verify_peer_confirmation(&out_a.confirmation_mac).is_ok());
        assert!(out_a.verify_peer_confirmation(&out_b.confirmation_mac).is_ok());

        let c_nonce = [1u8; 16];
        let h_nonce = [2u8; 16];
        let dev_id = [3u8; 16];
        let ke_a = out_a.into_session_key();
        let ke_b = out_b.into_session_key();
        assert_eq!(ke_a.as_bytes(), ke_b.as_bytes());

        let root = derive_root_psk(ke_a.as_bytes(), &c_nonce, &h_nonce, &dev_id);
        let (k_c2h, k_h2c) = derive_directional_keys(&root, &c_nonce, &h_nonce);
        assert_ne!(&*k_c2h, &*k_h2c);

        // Wrong PIN must never confirm.
        let bad_w = derive_spake2_w(b"000000", 0x00).unwrap();
        let (pa2, _) = PartyA::<Spake2P256>::start(
            &bad_w,
            SPAKE2_ID_CLIENT,
            SPAKE2_ID_HOST,
            SPAKE2_AAD,
            &mut rng,
        )
        .unwrap();
        let (_pb2, out_b2) = spake2_host_respond(&w, &pa2).unwrap();
        assert!(out_b2.verify_peer_confirmation(&[0u8; 32]).is_err());
    }

    #[test]
    fn key_nonce_pairs_never_repeat_across_reconnects() {
        let root = [0x42u8; 32];
        let mut seen: HashSet<([u8; 32], [u8; 12])> = HashSet::new();
        for conn in 0u8..5 {
            let c_nonce = [conn; 16];
            let h_nonce = [conn.wrapping_add(10); 16];
            let (k_c2h, k_h2c) = derive_directional_keys(&root, &c_nonce, &h_nonce);
            for seq in 1u64..=50 {
                assert!(seen.insert((*k_c2h, build_nonce(DIR_CLIENT_TO_HOST, seq))));
                assert!(seen.insert((*k_h2c, build_nonce(DIR_HOST_TO_CLIENT, seq))));
            }
        }
    }
}
